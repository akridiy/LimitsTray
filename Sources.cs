using System.Diagnostics;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

record Limit(string Name, double? Left, DateTimeOffset? Reset)
{
    public string Percent => Left is not double p ? "—" : p is > 0 and < 1 ? "<1%" : $"{p:0}%";
    public string ResetDate => FormatResetDate("ru");
    public string FormatResetDate(string? lang, TimeZoneInfo? timeZone = null) =>
        Reset is DateTimeOffset end ? L.FormatDateTime(end, lang, timeZone) : "—";
    public string Countdown(DateTimeOffset now, string? lang = null)
    {
        if (Reset is not DateTimeOffset end)
            return Left == null ? L.T(lang, "Нет данных", "No data") : L.T(lang, "Без срока", "No expiry");
        if (end <= now) return L.T(lang, "Ждём", "Pending");
        return L.FormatCountdown(end - now, lang);
    }
    public string When(DateTimeOffset now, string? lang = null, TimeZoneInfo? timeZone = null)
    {
        if (Reset is not DateTimeOffset end)
            return Left == null ? L.T(lang, "Нет данных", "No data") : L.T(lang, "Срок не указан", "No reset time");
        if (end <= now) return L.T(lang, "Ждём обновления", "Waiting for refresh");
        return $"{L.FormatDateTime(end, lang, timeZone)}   ·   {L.FormatCountdown(end - now, lang)}";
    }
}
enum SourceKind { Unknown, Live, FallbackLogs, Cache }

record Snapshot(DateTimeOffset At, Limit[] Rows, string? Account = null, SourceKind Source = SourceKind.Unknown)
{
    public bool HasExpiredReset(DateTimeOffset now) =>
        Rows.Any(r => r.Reset is { } end && end <= now);

    public bool IsStale(DateTimeOffset now, TimeSpan? maxAge = null) =>
        Source != SourceKind.Live || HasExpiredReset(now) || (now - At) > (maxAge ?? TimeSpan.FromMinutes(30));
}

static class Sources
{
    static readonly string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
    public static readonly string Cache = Path.Combine(Environment.GetFolderPath(
        Environment.SpecialFolder.LocalApplicationData), "LimitsTray", "last.json");

    public static Snapshot? ParseCodex(string line)
    {
        var e = JsonNode.Parse(line);
        if (e?["type"]?.ToString() != "event_msg" || e["payload"]?["type"]?.ToString() != "token_count" ||
            e["payload"]?["rate_limits"] is not JsonObject q ||
            q["limit_id"]?.ToString() is string id && id != "codex") return null;
        List<Limit> rows = [];
        foreach (var key in new[] { "primary", "secondary" })
        {
            if (q[key] is not JsonObject w || w["used_percent"] == null) continue;
            var name = (int?)w["window_minutes"] switch
            {
                300 => "5 часов",
                10080 => "Неделя",
                int n when n % 60 == 0 => $"{n / 60} ч",
                int n => $"{n} мин",
                _ => key == "primary" ? "Основной" : "Дополнительный"
            };
            rows.Add(new(name, Math.Clamp(100 - (double)w["used_percent"]!, 0, 100),
                (long?)w["resets_at"] is long s ? DateTimeOffset.FromUnixTimeSeconds(s) : null));
        }
        return rows.Count == 0 ? null : new(DateTimeOffset.Parse((string)e["timestamp"]!), rows.ToArray(), null, SourceKind.FallbackLogs);
    }

    public static Snapshot? Codex()
    {
        string root = Path.Combine(Environment.GetEnvironmentVariable("CODEX_HOME") ?? Path.Combine(home, ".codex"), "sessions");
        Snapshot? best = null;
        foreach (var f in new DirectoryInfo(root).EnumerateFiles("*.jsonl", SearchOption.AllDirectories)
            .OrderByDescending(f => f.LastWriteTimeUtc).Take(20))
        {
            if (best != null && f.LastWriteTimeUtc < best.At.UtcDateTime) break;
            try
            {
                using var stream = f.Open(FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
                // Only inspect recent events, even for multi-gigabyte transcripts.
                stream.Position = Math.Max(0, stream.Length - 1024 * 1024);
                using var reader = new StreamReader(stream);
                if (stream.Position != 0) reader.ReadLine();
                while (reader.ReadLine() is string line)
                {
                    if (!line.Contains("\"rate_limits\":{") || !line.Contains("\"token_count\"")) continue;
                    try
                    {
                        var s = ParseCodex(line);
                        if (s != null && (best == null || s.At > best.At)) best = s;
                    }
                    catch (JsonException) { } // A writer may still be appending this event.
                }
            }
            catch (IOException) { }
        }
        return best;
    }

    public static Limit[] Models(JsonArray configs)
    {
        List<Limit> rows = [];
        foreach (var c in configs)
        {
            if (c?["label"] is not JsonNode label || c["quotaInfo"] is not JsonObject q) continue;
            DateTimeOffset? reset = DateTimeOffset.TryParse((string?)q["resetTime"], out var date) ? date : null;
            double? left = (double?)q["remainingFraction"] is double v ? Math.Clamp(v * 100, 0, 100) :
                reset != null ? 0 : null;
            rows.Add(new(label.ToString(), left, reset));
        }
        return rows.GroupBy(r => Regex.Replace(r.Name, @" \((XHigh|High|Medium|Low|Minimal)\)$", ""))
            .SelectMany(g => g.Select(r => (r.Left, r.Reset)).Distinct().Count() == 1 ?
                new[] { g.First() with { Name = g.Key } }.AsEnumerable() : g).ToArray();
    }

    public static Limit[] Quotas(JsonArray groups, Limit[] models)
    {
        List<Limit> rows = [];
        HashSet<string> covered = [];
        foreach (var group in groups)
        {
            if (group?["buckets"] is not JsonArray buckets) continue;
            string name = Regex.Replace(group["displayName"]?.ToString() ?? "", @" Models$", "");
            foreach (var b in buckets.OrderBy(b => b?["window"]?.ToString() switch
                { "5h" => 0, "daily" or "24h" => 1, _ => 2 }))
            {
                if (b == null) continue;
                string period = b["window"]?.ToString() switch
                {
                    "5h" => "5 часов",
                    "daily" or "24h" => "Сутки",
                    "weekly" or "7d" => "Неделя",
                    string w => w,
                    _ => b["displayName"]?.ToString() ?? ""
                };
                DateTimeOffset? reset = DateTimeOffset.TryParse((string?)b["resetTime"], out var date) ? date : null;
                if (b["remainingFraction"] == null && reset == null) continue;
                double left = Math.Clamp(((double?)b["remainingFraction"] ?? 0) * 100, 0, 100);
                rows.Add(new(name.Length == 0 ? period : $"{name} · {period}", left, reset));
                if (name.Length > 0) covered.Add(name);
            }
        }
        if (rows.Count == 0)
            return models.GroupBy(m => (Name: m.Name.StartsWith("Gemini ") && m.Left != null ? "Gemini" : m.Name, m.Left, m.Reset))
                .Select(g => g.Count() > 1 ? g.First() with { Name = g.Key.Name } : g.First()).ToArray();
        rows.AddRange(models.Where(m => !covered.Any(name => m.Name == name || m.Name.StartsWith(name + " "))));
        return rows.ToArray();
    }

    public static async Task<Snapshot?> Antigravity()
    {
        using var processes = new ProcessList();
        if (processes.Servers.Length == 0) return null;
        foreach (var folder in new[] { "antigravity", "antigravity-cli" })
        {
            var dir = new DirectoryInfo(Path.Combine(home, ".gemini", folder, "daemon"));
            if (!dir.Exists) continue;
            foreach (var file in dir.EnumerateFiles("hub_*.json").OrderByDescending(f => f.LastWriteTimeUtc).Take(10))
            {
                try
                {
                    var hub = JsonNode.Parse(File.ReadAllText(file.FullName))!;
                    var server = processes.Servers.FirstOrDefault(p => p.Id == (int)hub["pid"]!);
                    if (server == null || server.StartTime.ToUniversalTime() > file.LastWriteTimeUtc) continue;
                    int port = (int)hub["httpPort"]!;
                    using var client = LocalServer.Create(server, port);
                    async Task<JsonNode?> Read(string method)
                    {
                        using var req = new HttpRequestMessage(HttpMethod.Post,
                            $"http://127.0.0.1:{port}/exa.language_server_pb.LanguageServerService/{method}");
                        req.Headers.Add("X-Codeium-Csrf-Token", (string)hub["csrfToken"]!);
                        req.Headers.Add("Connect-Protocol-Version", "1");
                        req.Content = new StringContent("{}", Encoding.UTF8, "application/json");
                        using var res = await client.SendAsync(req);
                        return res.IsSuccessStatusCode ? JsonNode.Parse(await res.Content.ReadAsStringAsync()) : null;
                    }
                    Limit[] models = [];
                    string? account = null;
                    try
                    {
                        var obj = await Read("GetUserStatus");
                        account = BurnHistory.HashAccount(obj?["userStatus"]?["email"]?.ToString()
                            ?? obj?["userStatus"]?["userId"]?.ToString());
                        if (obj?["userStatus"]?["cascadeModelConfigData"]?["clientModelConfigs"] is JsonArray configs)
                            models = Models(configs);
                    }
                    catch (Exception ex) { Debug.WriteLine(ex.GetType().Name); }
                    JsonArray groups = [];
                    try
                    {
                        var summary = await Read("RetrieveUserQuotaSummary");
                        if (summary?["response"]?["groups"] is JsonArray list) groups = list;
                    }
                    catch (Exception ex) { Debug.WriteLine(ex.GetType().Name); }
                    var rows = Quotas(groups, models);
                    if (rows.Length > 0) return new(DateTimeOffset.Now, rows, account, SourceKind.Live);
                }
                catch (Exception ex) { Debug.WriteLine(ex.GetType().Name); }
            }
        }
        return null;
    }
    sealed class ProcessList : IDisposable
    {
        public readonly Process[] Servers = Process.GetProcessesByName("language_server");
        public void Dispose() { foreach (var p in Servers) p.Dispose(); }
    }
}
