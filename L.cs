using System.Globalization;

static class L
{
    static readonly CultureInfo RuCulture = CultureInfo.GetCultureInfo("ru-RU");
    static readonly CultureInfo EnCulture = CultureInfo.InvariantCulture;

    public static string Normalize(string? lang) =>
        string.Equals(lang?.Trim(), "en", StringComparison.OrdinalIgnoreCase) ? "en" : "ru";

    public static bool IsEnglish(string? lang) => Normalize(lang) == "en";

    public static string DefaultFor(CultureInfo? uiCulture = null)
    {
        var culture = uiCulture ?? CultureInfo.CurrentUICulture;
        return string.Equals(culture.TwoLetterISOLanguageName, "ru", StringComparison.OrdinalIgnoreCase) ? "ru" : "en";
    }

    public static string T(string? lang, string ru, string en) => IsEnglish(lang) ? en : ru;

    public static CultureInfo Culture(string? lang) => IsEnglish(lang) ? EnCulture : RuCulture;

    public static string FormatDateTime(DateTimeOffset at, string? lang, TimeZoneInfo? timeZone = null)
    {
        var local = timeZone == null ? at.LocalDateTime : TimeZoneInfo.ConvertTime(at.ToUniversalTime(), timeZone).DateTime;
        return IsEnglish(lang)
            ? local.ToString("MMM d, HH:mm", EnCulture)
            : local.ToString("dd.MM HH:mm", RuCulture);
    }

    public static string FormatTime(DateTimeOffset at, string? lang, TimeZoneInfo? timeZone = null)
    {
        var local = timeZone == null ? at.LocalDateTime : TimeZoneInfo.ConvertTime(at.ToUniversalTime(), timeZone).DateTime;
        return local.ToString("HH:mm", Culture(lang));
    }

    public static string FormatDecimal(double value, string? lang, string format = "0.0") =>
        value.ToString(format, Culture(lang));

    public static string FormatDuration(double hours, string? lang)
    {
        long totalMin = Math.Max(1, (long)Math.Round(hours * 60));
        long days = totalMin / (24 * 60);
        long remHours = (totalMin % (24 * 60)) / 60;
        long mins = totalMin % 60;
        if (IsEnglish(lang))
        {
            if (days > 0) return remHours > 0 ? $"{days}d {remHours}h" : $"{days}d";
            if (remHours > 0) return mins > 0 ? $"{remHours}h {mins}m" : $"{remHours}h";
            return $"{mins}m";
        }
        if (days > 0) return remHours > 0 ? $"{days} д {remHours} ч" : $"{days} д";
        if (remHours > 0) return mins > 0 ? $"{remHours} ч {mins} мин" : $"{remHours} ч";
        return $"{mins} мин";
    }

    public static string FormatCountdown(TimeSpan remaining, string? lang)
    {
        var t = TimeSpan.FromMinutes(Math.Ceiling(remaining.TotalMinutes));
        if (IsEnglish(lang))
            return t.Days > 0 ? $"{t.Days}d {t.Hours}h" :
                t.Hours > 0 ? $"{t.Hours}h {t.Minutes}m" : $"{t.Minutes}m";
        return t.Days > 0 ? $"{t.Days} д {t.Hours} ч" :
            t.Hours > 0 ? $"{t.Hours} ч {t.Minutes} мин" : $"{t.Minutes} мин";
    }

    public static string WindowName(string name, string? lang)
    {
        if (!IsEnglish(lang)) return name;
        int sep = name.LastIndexOf(" · ", StringComparison.Ordinal);
        if (sep >= 0)
            return name[..(sep + 3)] + TranslateUnitName(name[(sep + 3)..]);
        return TranslateUnitName(name);
    }

    static string TranslateUnitName(string part) => part switch
    {
        "5 часов" => "5 hours",
        "Неделя" => "Weekly",
        "Сутки" => "Daily",
        "Основной" => "Primary",
        "Дополнительный" => "Secondary",
        _ when part.EndsWith(" ч", StringComparison.Ordinal) => part[..^2] + " h",
        _ when part.EndsWith(" мин", StringComparison.Ordinal) => part[..^4] + " min",
        _ => part
    };
}
