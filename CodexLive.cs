using System.Diagnostics;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

enum CodexFetchStatus { Ok, Unavailable, TransientError, AuthOrPolicyError, InvalidResponse }

record CodexReadResult(CodexFetchStatus Status, Snapshot? Snapshot);

record CodexCommand(string FileName, string[] Arguments, bool UsesCmdShim = false);

static class CodexLive
{
    public const string ClientVersion = "1.3.1";
    public static readonly TimeSpan DefaultTimeout = TimeSpan.FromSeconds(8);
    static readonly char[] ForbiddenShimChars = ['\0', '\r', '\n', '"', '&', '|', '^', '<', '>', '%'];

    public static Func<CancellationToken, Task<CodexReadResult>>? ReaderOverride { get; set; }

    public static string BuildInitializeRequest(int id = 1) =>
        JsonSerializer.Serialize(new
        {
            id,
            method = "initialize",
            @params = new
            {
                clientInfo = new
                {
                    name = "LimitsTray",
                    title = "LimitsTray",
                    version = ClientVersion
                }
            }
        });

    public static string BuildInitializedNotification() =>
        """{"method":"initialized"}""";

    public static string BuildRateLimitsReadRequest(int id = 2) =>
        JsonSerializer.Serialize(new
        {
            id,
            method = "account/rateLimits/read"
        });

    public static CodexReadResult Read() =>
        ReadAsync(CancellationToken.None).GetAwaiter().GetResult();

    public static async Task<CodexReadResult> ReadAsync(CancellationToken cancellationToken = default)
    {
        if (ReaderOverride is { } testReader)
            return await testReader(cancellationToken).ConfigureAwait(false);

        var command = ResolveCommand();
        if (command == null)
            return new(CodexFetchStatus.Unavailable, null);

        using var cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        cts.CancelAfter(DefaultTimeout);

        var psi = CreateStartInfo(command);
        Process? process = null;
        Task? stderrDrain = null;
        try
        {
            process = Process.Start(psi);
            if (process == null)
                return new(CodexFetchStatus.Unavailable, null);

            // Drain stderr continuously without exposing or logging its contents.
            stderrDrain = DrainStreamAsync(process.StandardError, cts.Token);

            var stdin = process.StandardInput;
            var stdout = process.StandardOutput;

            await stdin.WriteLineAsync(BuildInitializeRequest(1).AsMemory(), cts.Token).ConfigureAwait(false);
            await stdin.FlushAsync(cts.Token).ConfigureAwait(false);

            var initResp = await ReadMatchingResponseAsync(stdout, 1, cts.Token).ConfigureAwait(false);
            if (initResp == null)
                return new(CodexFetchStatus.InvalidResponse, null);
            if (initResp["error"] is JsonNode initErr)
                return new(ClassifyError(initErr), null);

            await stdin.WriteLineAsync(BuildInitializedNotification().AsMemory(), cts.Token).ConfigureAwait(false);
            await stdin.WriteLineAsync(BuildRateLimitsReadRequest(2).AsMemory(), cts.Token).ConfigureAwait(false);
            await stdin.FlushAsync(cts.Token).ConfigureAwait(false);

            var rateResp = await ReadMatchingResponseAsync(stdout, 2, cts.Token).ConfigureAwait(false);
            if (rateResp == null)
                return new(CodexFetchStatus.InvalidResponse, null);
            if (rateResp["error"] is JsonNode rateErr)
                return new(ClassifyError(rateErr), null);

            var snapshot = ParseRateLimitsResult(rateResp["result"], DateTimeOffset.UtcNow);
            if (snapshot == null)
                return new(CodexFetchStatus.InvalidResponse, null);

            return new(CodexFetchStatus.Ok, snapshot);
        }
        catch (OperationCanceledException)
        {
            return new(CodexFetchStatus.TransientError, null);
        }
        catch (Exception ex) when (ex is System.ComponentModel.Win32Exception or IOException or InvalidOperationException)
        {
            return new(CodexFetchStatus.TransientError, null);
        }
        finally
        {
            SafeCloseProcess(process);
            if (stderrDrain != null)
            {
                try { await stderrDrain.WaitAsync(TimeSpan.FromMilliseconds(250)).ConfigureAwait(false); }
                catch { }
            }
            process?.Dispose();
        }
    }

    public static Snapshot? ParseRateLimitsResult(JsonNode? resultNode, DateTimeOffset observedUtc)
    {
        if (resultNode is not JsonObject result)
            return null;

        JsonObject? selected = null;
        if (result["rateLimitsByLimitId"] is JsonObject map)
        {
            // Strictly select "codex" when the map is present; never fall back to rateLimits.
            selected = map["codex"] as JsonObject;
        }
        else if (result["rateLimits"] is JsonObject legacy)
        {
            string? limitId = legacy["limitId"]?.ToString();
            if (limitId == null || limitId == "codex")
                selected = legacy;
        }

        if (selected == null)
            return null;

        string? rawAccount = selected["accountId"]?.ToString() ?? result["accountId"]?.ToString();
        string? accountHash = BurnHistory.HashAccount(rawAccount);

        List<Limit> rows = [];
        foreach (var key in new[] { "primary", "secondary" })
        {
            if (selected[key] is not JsonObject w) continue;

            double? used = TryGetNumber(w["usedPercent"]);
            int? mins = TryGetInt(w["windowDurationMins"]);
            DateTimeOffset? reset = TryGetEpochSeconds(w["resetsAt"]);

            // Skip completely empty window entries; keep entries with metadata so missing usedPercent displays "—" (never 0).
            if (used == null && mins == null && reset == null)
                continue;

            string name = mins switch
            {
                300 => "5 часов",
                10080 => "Неделя",
                int n when n > 0 && n % 60 == 0 => $"{n / 60} ч",
                int n when n > 0 => $"{n} мин",
                _ => key == "primary" ? "Основной" : "Дополнительный"
            };

            double? left = used is double u ? Math.Clamp(100.0 - u, 0.0, 100.0) : null;
            rows.Add(new Limit(name, left, reset));
        }

        return rows.Count == 0
            ? null
            : new Snapshot(observedUtc.ToUniversalTime(), rows.ToArray(), accountHash, SourceKind.Live);
    }

    public static async Task<JsonObject?> ReadMatchingResponseAsync(StreamReader reader, int expectedId, CancellationToken ct)
    {
        int linesSeen = 0;
        while (linesSeen < 256)
        {
            ct.ThrowIfCancellationRequested();
            string? line = await reader.ReadLineAsync(ct).ConfigureAwait(false);
            if (line == null) return null;
            if (string.IsNullOrWhiteSpace(line)) continue;
            linesSeen++;

            JsonNode? node;
            try { node = JsonNode.Parse(line); }
            catch (JsonException) { continue; }

            if (node is not JsonObject obj) continue;
            if (TryGetInt(obj["id"]) == expectedId)
                return obj;
        }
        return null;
    }

    public static CodexFetchStatus ClassifyError(JsonNode errorNode)
    {
        if (errorNode is JsonObject err)
        {
            int? code = TryGetInt(err["code"]);
            if (code is 401 or 403 or -32001 or -32002 or -32003)
                return CodexFetchStatus.AuthOrPolicyError;

            string msg = (err["message"]?.ToString() ?? "").ToLowerInvariant();
            if (msg.Contains("unauthorized") || msg.Contains("unauthenticated") ||
                msg.Contains("auth") || msg.Contains("login") ||
                msg.Contains("forbidden") || msg.Contains("policy") ||
                msg.Contains("permission") || msg.Contains("api key") ||
                msg.Contains("api_key"))
            {
                return CodexFetchStatus.AuthOrPolicyError;
            }
        }
        return CodexFetchStatus.TransientError;
    }

    public static CodexCommand? ResolveCommand(string? pathEnv = null)
    {
        string paths = pathEnv ?? Environment.GetEnvironmentVariable("PATH") ?? "";
        var dirs = paths.Split(';', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);

        foreach (var rawDir in dirs)
        {
            string dir = rawDir.Trim('"');
            if (!IsSafePath(dir) || !Directory.Exists(dir)) continue;

            string exe = Path.Combine(dir, "codex.exe");
            if (IsSafeExistingFile(exe))
                return new CodexCommand(exe, ["app-server", "--listen", "stdio://"], false);

            // Prefer direct node.exe + official npm codex.js entry point to avoid cmd.exe.
            string cmd = Path.Combine(dir, "codex.cmd");
            if (IsSafeExistingFile(cmd))
            {
                string nodeJsEntry = Path.Combine(dir, "node_modules", "@openai", "codex", "bin", "codex.js");
                string nodeExe = Path.Combine(dir, "node.exe");
                if (IsSafeExistingFile(nodeJsEntry))
                {
                    string resolvedNode = IsSafeExistingFile(nodeExe) ? nodeExe : FindExecutableInPath("node.exe", dirs) ?? "";
                    if (!string.IsNullOrEmpty(resolvedNode))
                        return new CodexCommand(resolvedNode, [nodeJsEntry, "app-server", "--listen", "stdio://"], false);
                }

                // Safe fallback for official npm shim with strict path validation and literal args.
                return new CodexCommand(cmd, ["app-server", "--listen", "stdio://"], true);
            }
        }
        return null;
    }

    public static bool IsSafePath(string path) =>
        !string.IsNullOrWhiteSpace(path) && path.IndexOfAny(ForbiddenShimChars) < 0;

    static bool IsSafeExistingFile(string path) => IsSafePath(path) && File.Exists(path);

    static string? FindExecutableInPath(string name, string[] dirs)
    {
        foreach (var rawDir in dirs)
        {
            string dir = rawDir.Trim('"');
            if (!IsSafePath(dir)) continue;
            string candidate = Path.Combine(dir, name);
            if (IsSafeExistingFile(candidate)) return candidate;
        }
        return null;
    }

    static ProcessStartInfo CreateStartInfo(CodexCommand cmd)
    {
        var psi = new ProcessStartInfo
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardInputEncoding = new UTF8Encoding(false),
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8
        };

        if (cmd.UsesCmdShim)
        {
            string comspec = Environment.GetEnvironmentVariable("COMSPEC") ?? "cmd.exe";
            psi.FileName = comspec;
            psi.Arguments = $"/d /s /c \"\"{cmd.FileName}\" app-server --listen stdio://\"";
        }
        else
        {
            psi.FileName = cmd.FileName;
            foreach (var arg in cmd.Arguments)
                psi.ArgumentList.Add(arg);
        }
        return psi;
    }

    static async Task DrainStreamAsync(StreamReader reader, CancellationToken ct)
    {
        var buffer = new char[1024];
        try
        {
            while (await reader.ReadAsync(buffer.AsMemory(), ct).ConfigureAwait(false) > 0) { }
        }
        catch { }
    }

    static void SafeCloseProcess(Process? process)
    {
        if (process == null) return;
        try { process.StandardInput.Close(); } catch { }
        try
        {
            if (!process.HasExited && !process.WaitForExit(300))
                process.Kill(entireProcessTree: true);
        }
        catch { }
    }

    static double? TryGetNumber(JsonNode? node)
    {
        if (node is not JsonValue val) return null;
        if (val.TryGetValue<double>(out var d) && double.IsFinite(d)) return d;
        return null;
    }

    static int? TryGetInt(JsonNode? node)
    {
        if (node is not JsonValue val) return null;
        if (val.TryGetValue<int>(out var i)) return i;
        if (val.TryGetValue<long>(out var l) && l is >= int.MinValue and <= int.MaxValue) return (int)l;
        if (val.TryGetValue<double>(out var d) && double.IsFinite(d) && Math.Abs(d - Math.Round(d)) < 1e-9 && d is >= int.MinValue and <= int.MaxValue)
            return (int)Math.Round(d);
        return null;
    }

    static DateTimeOffset? TryGetEpochSeconds(JsonNode? node)
    {
        if (node is not JsonValue val) return null;
        if (val.TryGetValue<long>(out var l))
            return l > 0 ? DateTimeOffset.FromUnixTimeSeconds(l) : null;
        if (val.TryGetValue<double>(out var d) && double.IsFinite(d) && d > 0)
            return DateTimeOffset.FromUnixTimeSeconds((long)Math.Floor(d));
        return null;
    }
}

sealed class RefreshCoordinator
{
    public TimeSpan MinHoverInterval { get; set; } = TimeSpan.FromSeconds(10);
    public TimeSpan MinBackgroundInterval { get; set; } = TimeSpan.FromSeconds(25);
    public TimeSpan BaseBackoff { get; set; } = TimeSpan.FromSeconds(15);
    public TimeSpan MaxBackoff { get; set; } = TimeSpan.FromMinutes(5);
    public TimeSpan UnavailableBackoff { get; set; } = TimeSpan.FromMinutes(2);

    public DateTimeOffset? LastLiveAttemptUtc { get; private set; }
    public DateTimeOffset? NextAllowedLiveUtc { get; private set; }
    public int ConsecutiveFailures { get; private set; }
    public bool AuthOrPolicyBlocked { get; private set; }

    public bool ShouldAttemptLive(DateTimeOffset nowUtc, bool fromHover)
    {
        if (AuthOrPolicyBlocked) return false;
        if (NextAllowedLiveUtc is { } next && nowUtc < next) return false;
        if (LastLiveAttemptUtc is { } last)
        {
            var minGap = fromHover ? MinHoverInterval : MinBackgroundInterval;
            if (nowUtc - last < minGap) return false;
        }
        return true;
    }

    public void MarkLiveAttempt(DateTimeOffset nowUtc) => LastLiveAttemptUtc = nowUtc;

    public void RecordLiveResult(CodexFetchStatus status, DateTimeOffset nowUtc)
    {
        switch (status)
        {
            case CodexFetchStatus.Ok:
                ConsecutiveFailures = 0;
                AuthOrPolicyBlocked = false;
                NextAllowedLiveUtc = null;
                break;
            case CodexFetchStatus.AuthOrPolicyError:
                ConsecutiveFailures++;
                AuthOrPolicyBlocked = true;
                NextAllowedLiveUtc = DateTimeOffset.MaxValue;
                break;
            case CodexFetchStatus.Unavailable:
                ConsecutiveFailures++;
                NextAllowedLiveUtc = nowUtc + UnavailableBackoff;
                break;
            default:
                ConsecutiveFailures++;
                double mult = Math.Pow(2, Math.Min(ConsecutiveFailures - 1, 6));
                var delay = TimeSpan.FromSeconds(Math.Min(MaxBackoff.TotalSeconds, BaseBackoff.TotalSeconds * mult));
                NextAllowedLiveUtc = nowUtc + delay;
                break;
        }
    }
}
