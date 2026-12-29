using System.Globalization;
using System.Text.Json;
using Microsoft.Win32;

sealed class Settings
{
    public static void UpdateStartup(ToolStripMenuItem item, bool toggle, string? lang = null)
    {
        const string path = @"Software\Microsoft\Windows\CurrentVersion\Run";
        const string name = "LimitsTray";
        string command = $"\"{Application.ExecutablePath}\"";
        try
        {
            using var key = toggle ? Registry.CurrentUser.CreateSubKey(path) : Registry.CurrentUser.OpenSubKey(path);
            bool enabled = string.Equals(key?.GetValue(name) as string, command, StringComparison.OrdinalIgnoreCase);
            if (toggle)
            {
                if (enabled) key!.DeleteValue(name, false);
                else key!.SetValue(name, command);
            }
            item.Checked = toggle ? !enabled : enabled;
            item.Enabled = true;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or System.Security.SecurityException)
        {
            item.Enabled = false;
            if (toggle) MessageBox.Show(L.T(lang, "Windows не разрешила изменить автозапуск.", "Windows did not allow changing startup."), name);
        }
    }

    static readonly string FileName = Path.Combine(Path.GetDirectoryName(Sources.Cache)!, "settings.json");
    public bool HideEmpty { get; set; } = true;
    public bool ResetNews { get; set; }
    public bool ShowForecast { get; set; } = true;
    public string Theme { get; set; } = "dark"; // "dark", "light"
    public string Language { get; set; } = "ru"; // "ru", "en"; default preserves Russian for legacy configs
    public HashSet<string> Hidden { get; set; } = [];
    public bool Show(Limit row) => !Hidden.Contains(row.Name) && (!HideEmpty || row.Left != null || row.Reset != null);

    public static Settings Load(string? filePath = null, CultureInfo? uiCulture = null)
    {
        string target = filePath ?? FileName;
        if (!File.Exists(target))
            return new() { Language = L.DefaultFor(uiCulture) };
        try
        {
            if (JsonSerializer.Deserialize<Settings>(File.ReadAllText(target)) is { Hidden: not null } saved)
            {
                saved.Language = L.Normalize(saved.Language);
                return saved;
            }
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException) { }
        return new() { Language = "ru" };
    }

    public void Save(string? filePath = null)
    {
        string target = filePath ?? FileName;
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(target)!);
            File.WriteAllText(target + ".tmp", JsonSerializer.Serialize(this));
            File.Move(target + ".tmp", target, true);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            MessageBox.Show(L.T(Language,
                "Не удалось сохранить настройки. Они действуют до выхода.",
                "Failed to save settings. They apply until exit."), "LimitsTray");
        }
    }
}
