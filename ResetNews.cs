using System.Net.Http;
using System.Text.Json.Nodes;

sealed record ResetNews(DateTimeOffset Updated, DateTimeOffset? Last, int Day, int TwoDays,
    bool Watch, DateTimeOffset? Start, DateTimeOffset? End, DateTimeOffset? Target)
{
    public const string Site = "https://codex-reset.com/";
    static readonly HttpClient client = new(new HttpClientHandler
    {
        AllowAutoRedirect = false, UseCookies = false
    }) { Timeout = TimeSpan.FromSeconds(12), MaxResponseContentBufferSize = 512 * 1024 };

    public static DateTimeOffset NextCheck { get; private set; }
    public static async Task<ResetNews> Fetch(CancellationToken token)
    {
        NextCheck = DateTimeOffset.UtcNow.AddMinutes(15);
        using var request = new HttpRequestMessage(HttpMethod.Get, Site + "api/forecast");
        request.Headers.UserAgent.ParseAdd("LimitsTray/1.3.0 (+https://github.com/akridiy/LimitsTray)");
        using var response = await client.SendAsync(request, token).ConfigureAwait(false);
        if (response.Headers.RetryAfter is { } retry)
        {
            var until = retry.Date ?? DateTimeOffset.UtcNow + retry.Delta;
            if (until > NextCheck) NextCheck = until.Value;
        }
        response.EnsureSuccessStatusCode();
        return Parse(await response.Content.ReadAsStringAsync(token).ConfigureAwait(false));
    }

    public static ResetNews Parse(string json)
    {
        var root = JsonNode.Parse(json)!;
        var p = root["probabilities"]!;
        int Percent(string field) => (int)p[field]! is >= 0 and <= 100 and var n ? n : throw new FormatException();
        var alert = root["latest_alert"];
        bool watch = (string?)alert?["kind"] == "watch" && (string?)alert?["state"] == "active";
        var window = watch ? alert?["window"] : null;
        return new((DateTimeOffset)root["updated_at"]!, (DateTimeOffset?)root["last_reset_at"],
            Percent("rounded_24h"), Percent("rounded_48h"), watch,
            (DateTimeOffset?)window?["start_at"], (DateTimeOffset?)window?["end_at"],
            (DateTimeOffset?)window?["target_at"]);
    }

    public bool Fresh(DateTimeOffset now) => Updated >= now.AddHours(-1) && Updated <= now.AddMinutes(5);
    public bool Active(DateTimeOffset now) => Watch && (End == null || End > now);
    public string Schedule(DateTimeOffset now, string? lang = null, TimeZoneInfo? timeZone = null)
    {
        if (!Active(now)) return L.T(lang, "Нет активных анонсов", "No active alerts");
        if (Target is { } time && time > now)
            return new Limit("", 0, time).When(now, lang, timeZone);
        if (Start is { } a && End is { } b && a < b)
            return $"{L.FormatDateTime(a, lang, timeZone)} – {L.FormatDateTime(b, lang, timeZone)}";
        return L.T(lang, "Время пока не указано", "Time not specified");
    }

    public string? Notification(ResetNews? previous, DateTimeOffset now, string? lang = null, TimeZoneInfo? timeZone = null)
    {
        if (previous == null || !Fresh(now) || Updated <= previous.Updated) return null;
        if (Last is { } last && last > (previous.Last ?? previous.Updated) && last <= now)
            return L.IsEnglish(lang)
                ? $"Codex reset detected at {L.FormatTime(last, lang, timeZone)}. Check your limits."
                : $"Зафиксирован сброс Codex в {L.FormatTime(last, lang, timeZone)}. Проверьте свои лимиты.";
        if (Active(now) && (!previous.Active(now) || Start != previous.Start || Target != previous.Target))
            return L.T(lang, "Возможен сброс Codex. ", "Possible Codex reset. ") + Schedule(now, lang, timeZone);
        return null;
    }
}
