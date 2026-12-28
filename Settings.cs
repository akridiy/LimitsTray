using System.Text.Json;
using Microsoft.Win32;

sealed class Settings
{
    public static void UpdateStartup(ToolStripMenuItem item, bool toggle)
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
            if (toggle) MessageBox.Show("Windows не разрешила изменить автозапуск.", name);
        }
    }

    static readonly string FileName = Path.Combine(Path.GetDirectoryName(Sources.Cache)!, "settings.json");
    public bool HideEmpty { get; set; } = true;
    public bool ResetNews { get; set; }
    public bool ShowForecast { get; set; } = true;
    public string Theme { get; set; } = "dark"; // "dark", "light"
    public HashSet<string> Hidden { get; set; } = [];
    public bool Show(Limit row) => !Hidden.Contains(row.Name) && (!HideEmpty || row.Left != null || row.Reset != null);

    public static Settings Load()
    {
        try
        {
            if (File.Exists(FileName) && JsonSerializer.Deserialize<Settings>(File.ReadAllText(FileName)) is { Hidden: not null } saved)
                return saved;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException) { }
        return new();
    }

    public void Save()
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(FileName)!);
            File.WriteAllText(FileName + ".tmp", JsonSerializer.Serialize(this));
            File.Move(FileName + ".tmp", FileName, true);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            MessageBox.Show("Не удалось сохранить настройки. Они действуют до выхода.", "LimitsTray");
        }
    }
}
