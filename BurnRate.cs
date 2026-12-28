using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

enum BurnStatus { Unknown, Ok, Warning, Critical }

record BurnPoint(DateTimeOffset At, double Left);

sealed class BurnSeries
{
    public string Source { get; set; } = "";
    public string Window { get; set; } = "";
    public string? Account { get; set; }
    public DateTimeOffset? Reset { get; set; }
    public long Epoch { get; set; } = 1;
    public List<BurnPoint> Points { get; set; } = [];
}

record BurnForecast(
    BurnStatus Status,
    double? RatePerHour,
    double? RunwayHours,
    double? ProjectedPct,
    double? DeficitHours,
    bool Volatile,
    double? MinRate,
    double? MaxRate,
    string Line1,
    string Line2)
{
    public string Icon => Status switch
    {
        BurnStatus.Ok => "🟢",
        BurnStatus.Warning => "🟡",
        BurnStatus.Critical => "🔴",
        _ => "⚪"
    };

    public string SimpleText(DateTimeOffset now, TimeZoneInfo? timeZone = null)
    {
        if (Status == BurnStatus.Unknown || Volatile)
            return "Прогноз недоступен";

        if (Status == BurnStatus.Critical)
        {
            if (RunwayHours is not double runwayH || runwayH <= 0 || double.IsNaN(runwayH) || double.IsInfinity(runwayH))
                return "Прогноз недоступен";
            var tz = timeZone ?? TimeZoneInfo.Local;
            var exhaustLocal = TimeZoneInfo.ConvertTime(now.ToUniversalTime().AddHours(runwayH), tz);
            string when = runwayH > 24
                ? exhaustLocal.ToString("dd.MM HH:mm", CultureInfo.InvariantCulture)
                : exhaustLocal.ToString("HH:mm", CultureInfo.InvariantCulture);
            return $"Хватит примерно на {BurnStore.FormatDuration(runwayH)} (до {when})";
        }

        return ProjectedPct != null ? "Хватит до сброса" : "Прогноз недоступен";
    }
}

static class BurnHistory
{
    public static readonly string DefaultPath = Path.Combine(
        Path.GetDirectoryName(Sources.Cache)!, "burn_history.json");

    public static bool IsWeekly(string window) =>
        window.Contains("Неделя", StringComparison.OrdinalIgnoreCase) ||
        window.Contains("weekly", StringComparison.OrdinalIgnoreCase) ||
        window.Contains("7d", StringComparison.OrdinalIgnoreCase);

    public static string? HashAccount(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return null;
        var bytes = SHA256.HashData(Encoding.UTF8.GetBytes(raw.Trim().ToLowerInvariant()));
        return Convert.ToHexString(bytes, 0, 6).ToLowerInvariant();
    }
}

sealed class BurnStore
{
    readonly string? path;
    readonly Dictionary<string, BurnSeries> series = [];
    bool dirty;

    public BurnStore(string? filePath = null) => path = filePath;

    public IReadOnlyCollection<BurnSeries> All => series.Values;

    public static BurnStore Load(string? filePath = null)
    {
        var store = new BurnStore(filePath ?? BurnHistory.DefaultPath);
        try
        {
            if (store.path != null && File.Exists(store.path))
            {
                var list = JsonSerializer.Deserialize<List<BurnSeries>>(File.ReadAllText(store.path));
                if (list != null)
                {
                    foreach (var s in list)
                    {
                        if (string.IsNullOrEmpty(s.Source) || string.IsNullOrEmpty(s.Window) || s.Points == null) continue;
                        store.series[$"{s.Source}\n{s.Window}"] = s;
                    }
                }
            }
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException) { }
        return store;
    }

    public bool RecordSnapshot(string source, Snapshot? snapshot)
    {
        if (snapshot == null) return false;
        if (snapshot.Source is SourceKind.FallbackLogs or SourceKind.Cache) return false;
        bool changed = false;
        foreach (var row in snapshot.Rows)
        {
            if (row.Left is not double left) continue;
            if (Record(source, row.Name, left, row.Reset, snapshot.At, snapshot.Account))
                changed = true;
        }
        return changed;
    }

    public bool Record(string source, string window, double remainingPct, DateTimeOffset? resetUtc,
        DateTimeOffset observedUtc, string? accountHash = null)
    {
        double clamped = Math.Clamp(remainingPct, 0, 100);
        var at = observedUtc.ToUniversalTime();
        var reset = resetUtc?.ToUniversalTime();
        string key = $"{source}\n{window}";

        if (!series.TryGetValue(key, out var s))
        {
            s = new BurnSeries { Source = source, Window = window, Account = accountHash, Reset = reset, Epoch = 1 };
            series[key] = s;
        }
        else
        {
            var last = s.Points.Count > 0 ? s.Points[^1] : null;
            bool accountChanged = accountHash != null && s.Account != null && accountHash != s.Account
                || (accountHash == null) != (s.Account == null) && s.Points.Count > 0;
            bool resetChanged = (reset == null) != (s.Reset == null)
                || (reset is { } r1 && s.Reset is { } r2 && Math.Abs((r1 - r2).TotalMinutes) > 5);

            // Ignore duplicate or out-of-order snapshots (except when account/reset clearly changed).
            if (!accountChanged && !resetChanged && last != null && at <= last.At)
                return false;

            bool quotaIncreased = last != null && clamped > last.Left + 1.0;
            if (accountChanged || resetChanged || quotaIncreased)
            {
                s.Epoch++;
                s.Account = accountHash;
                s.Reset = reset;
                s.Points.Clear();
            }
            else if (reset != null)
            {
                s.Reset = reset;
            }
        }

        s.Points.Add(new(at, clamped));
        Prune(s, at);
        dirty = true;
        return true;
    }

    static void Prune(BurnSeries s, DateTimeOffset nowUtc)
    {
        bool weekly = BurnHistory.IsWeekly(s.Window);
        var maxAge = weekly ? TimeSpan.FromHours(24) : TimeSpan.FromHours(6);
        int maxCount = weekly ? 240 : 120;
        var cutoff = nowUtc - maxAge;
        if (s.Points.Count > 0 && s.Points[0].At < cutoff)
            s.Points.RemoveAll(p => p.At < cutoff);
        if (s.Points.Count > maxCount)
            s.Points.RemoveRange(0, s.Points.Count - maxCount);
    }

    public BurnForecast Evaluate(string source, Limit row, DateTimeOffset now)
    {
        var nowUtc = now.ToUniversalTime();
        if (row.Reset is { } end && end.ToUniversalTime() <= nowUtc)
            return new(BurnStatus.Unknown, null, null, null, null, false, null, null,
                "Ожидается обновление", "Ожидается обновление");

        if (row.Left is not double leftRaw)
            return new(BurnStatus.Unknown, null, null, null, null, false, null, null,
                "Нет данных", "Недостаточно данных");

        double left = Math.Clamp(leftRaw, 0, 100);
        if (left <= 0)
            return new(BurnStatus.Critical, null, 0, 0, row.Reset is { } r ? Math.Max(0, (r.ToUniversalTime() - nowUtc).TotalHours) : null,
                false, null, null, "Квота исчерпана", "Квота исчерпана");

        string key = $"{source}\n{row.Name}";
        if (!series.TryGetValue(key, out var s) || s.Points.Count == 0)
            return new(BurnStatus.Unknown, null, null, null, null, false, null, null,
                "Мало данных", "Недостаточно данных");

        return EvaluateSeries(s, left, row.Reset, nowUtc);
    }

    public static BurnForecast EvaluateSeries(BurnSeries s, double remainingPct, DateTimeOffset? reset, DateTimeOffset now)
    {
        var nowUtc = now.ToUniversalTime();
        var resetUtc = reset?.ToUniversalTime();
        double left = Math.Clamp(remainingPct, 0, 100);

        if (resetUtc is { } end && end <= nowUtc)
            return new(BurnStatus.Unknown, null, null, null, null, false, null, null,
                "Ожидается обновление", "Ожидается обновление");

        if (left <= 0)
            return new(BurnStatus.Critical, null, 0, 0, resetUtc is { } r ? Math.Max(0, (r - nowUtc).TotalHours) : null,
                false, null, null, "Квота исчерпана", "Квота исчерпана");

        bool weekly = BurnHistory.IsWeekly(s.Window);
        var staleLimit = weekly ? TimeSpan.FromHours(6) : TimeSpan.FromMinutes(60);
        var lookback = weekly ? TimeSpan.FromHours(24) : TimeSpan.FromMinutes(120);

        if (s.Points.Count == 0)
            return new(BurnStatus.Unknown, null, null, null, null, false, null, null,
                "Мало данных", "Недостаточно данных");

        var last = s.Points[^1];
        if (nowUtc - last.At > staleLimit)
            return new(BurnStatus.Unknown, null, null, null, null, false, null, null,
                "Данные устарели", "Обновите сеанс");

        var seriesReset = s.Reset?.ToUniversalTime();
        bool resetMismatch = (resetUtc == null) != (seriesReset == null)
            || (resetUtc is { } r1 && seriesReset is { } r2 && Math.Abs((r1 - r2).TotalMinutes) > 5);
        if (resetMismatch)
            return new(BurnStatus.Unknown, null, null, null, null, false, null, null,
                "Мало данных", "Недостаточно данных");

        var windowStart = nowUtc - lookback;
        var sample = s.Points.Where(p => p.At >= windowStart && p.At <= nowUtc).OrderBy(p => p.At).ToList();
        if (sample.Count < 3 || (sample[^1].At - sample[0].At).TotalMinutes < 15)
            return new(BurnStatus.Unknown, null, null, null, null, false, null, null,
                "Мало данных", "Недостаточно данных");

        // Theil-Sen median slope: resistant to isolated spikes and uneven polling intervals.
        List<double> rates = [];
        for (int i = 0; i < sample.Count; i++)
        {
            for (int j = i + 1; j < sample.Count; j++)
            {
                double dtH = (sample[j].At - sample[i].At).TotalHours;
                if (dtH < 1.0 / 60.0) continue; // Skip near-simultaneous pairs (<1 min).
                double leftI = Math.Clamp(sample[i].Left, 0, 100);
                double leftJ = Math.Clamp(sample[j].Left, 0, 100);
                rates.Add(-(leftJ - leftI) / dtH);
            }
        }
        if (rates.Count == 0)
            return new(BurnStatus.Unknown, null, null, null, null, false, null, null,
                "Мало данных", "Недостаточно данных");

        rates.Sort();
        double medianRate = Math.Max(0, Percentile(rates, 0.5));
        double q1 = Math.Max(0, Percentile(rates, 0.25));
        double q3 = Math.Max(0, Percentile(rates, 0.75));
        double iqr = Math.Max(0, q3 - q1);
        bool isVolatile = medianRate >= 0.5 && iqr > Math.Max(2.0, medianRate * 0.75);

        // Zero or negligible observed consumption (never report infinity).
        if (medianRate < 0.05)
        {
            var zeroStatus = left < 5 ? BurnStatus.Warning : BurnStatus.Ok;
            string line2 = resetUtc != null
                ? left < 5 ? $"На грани · к сбросу ~{left:0}%" : $"К сбросу ~{left:0}%"
                : left < 5 ? "Мало остатка" : "Хватит";
            return new(zeroStatus, 0, null, left, 0, false, 0, 0, "Расход не наблюдался", line2);
        }

        double runwayH = left / medianRate;
        string rateText = isVolatile
            ? $"−{FormatRate(q1)}…{FormatRate(q3)} п.п./ч"
            : $"−{FormatRate(medianRate)} п.п./ч";
        string runwayLimitText = weekly
            ? (runwayH > 168 ? ">7 д" : $"~{FormatDuration(runwayH)}")
            : (runwayH > 24 ? ">24 ч" : $"~{FormatDuration(runwayH)}");
        string line1 = $"{rateText} · {runwayLimitText}";

        if (resetUtc is not { } target)
        {
            var st = left < 5 || runwayH < 1 ? BurnStatus.Warning : BurnStatus.Ok;
            return new(st, medianRate, runwayH, null, null, isVolatile, q1, q3, line1,
                st == BurnStatus.Warning ? "Мало остатка" : "Темп в норме");
        }

        double hoursLeft = (target - nowUtc).TotalHours;
        double projected = left - medianRate * hoursLeft;
        double deficit = Math.Max(0, hoursLeft - runwayH);

        BurnStatus status;
        string verdict;
        if (projected < 0 || runwayH < 0.85 * hoursLeft)
        {
            status = BurnStatus.Critical;
            verdict = deficit >= 1.0 / 60.0
                ? $"На {FormatDuration(deficit)} не хватит"
                : "Вероятно не хватит";
        }
        else if (projected < 5 || runwayH < 1.15 * hoursLeft)
        {
            status = BurnStatus.Warning;
            verdict = $"На грани · ~{Math.Max(0, projected):0}%";
        }
        else
        {
            status = BurnStatus.Ok;
            verdict = $"К сбросу ~{Math.Min(100, projected):0}%";
        }

        if (isVolatile) verdict += " · неустойчивый темп";
        return new(status, medianRate, runwayH, projected, deficit, isVolatile, q1, q3, line1, verdict);
    }

    public void Clear()
    {
        series.Clear();
        dirty = false;
        try
        {
            if (path != null && File.Exists(path)) File.Delete(path);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
    }

    public void Save()
    {
        if (path == null || !dirty) return;
        try
        {
            var dir = Path.GetDirectoryName(path);
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
            var json = JsonSerializer.Serialize(series.Values.ToList());
            var tmp = path + ".tmp";
            File.WriteAllText(tmp, json);
            File.Move(tmp, path, true);
            dirty = false;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
    }

    static double Percentile(List<double> sorted, double p)
    {
        if (sorted.Count == 1) return sorted[0];
        double idx = p * (sorted.Count - 1);
        int lo = (int)Math.Floor(idx);
        int hi = (int)Math.Ceiling(idx);
        return lo == hi ? sorted[lo] : sorted[lo] + (sorted[hi] - sorted[lo]) * (idx - lo);
    }

    static string FormatRate(double r) =>
        r < 10 && Math.Abs(r - Math.Round(r)) >= 0.05
            ? r.ToString("0.0", CultureInfo.GetCultureInfo("ru-RU"))
            : r.ToString("0", CultureInfo.GetCultureInfo("ru-RU"));

    public static string FormatDuration(double hours)
    {
        long totalMin = Math.Max(1, (long)Math.Round(hours * 60));
        long days = totalMin / (24 * 60);
        long remHours = (totalMin % (24 * 60)) / 60;
        long mins = totalMin % 60;
        if (days > 0) return remHours > 0 ? $"{days} д {remHours} ч" : $"{days} д";
        if (remHours > 0) return mins > 0 ? $"{remHours} ч {mins} мин" : $"{remHours} ч";
        return $"{mins} мин";
    }
}
