namespace Talkeys;

/// %LOCALAPPDATA%\Talkeys\Talkeys.log 에 남긴다. 맥 앱의 ~/Library/Logs/Talkeys.log와 같은 역할.
static class Log
{
    static readonly object Gate = new();
    public static readonly string Path = System.IO.Path.Combine(AppPaths.DataDir, "Talkeys.log");
    public static bool EchoToConsole;

    public static void Write(string message)
    {
        var line = $"{DateTime.Now:yyyy-MM-dd HH:mm:ss.fff} {message}";
        lock (Gate)
        {
            try
            {
                var info = new FileInfo(Path);
                if (info.Exists && info.Length > 2_000_000) File.Delete(Path);
                File.AppendAllText(Path, line + Environment.NewLine);
            }
            catch { }
            if (EchoToConsole) Console.WriteLine(line);
        }
    }
}

static class AppPaths
{
    public static readonly string DataDir = Ensure(System.IO.Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Talkeys"));
    public static readonly string ModelDir = Ensure(System.IO.Path.Combine(DataDir, "models"));
    public static string AppDir => AppContext.BaseDirectory;

    static string Ensure(string path) { Directory.CreateDirectory(path); return path; }
}
