using System.Text.Json;

namespace Talkeys;

enum DoubleTapKey { Ctrl, Alt, Shift }

sealed class Settings
{
    public DoubleTapKey Shortcut { get; set; } = DoubleTapKey.Ctrl;
    public bool LightMode { get; set; }
    public bool WelcomeShown { get; set; }

    static readonly string FilePath = Path.Combine(AppPaths.DataDir, "settings.json");

    public static Settings Load()
    {
        try
        {
            if (File.Exists(FilePath))
                return JsonSerializer.Deserialize<Settings>(File.ReadAllText(FilePath)) ?? new Settings();
        }
        catch (Exception error) { Log.Write($"설정 읽기 실패 {error.Message}"); }
        return new Settings();
    }

    public void Save()
    {
        try { File.WriteAllText(FilePath, JsonSerializer.Serialize(this, new JsonSerializerOptions { WriteIndented = true })); }
        catch (Exception error) { Log.Write($"설정 저장 실패 {error.Message}"); }
    }

    public static string Label(DoubleTapKey key) => S.DoubleTap(key.ToString());
}
