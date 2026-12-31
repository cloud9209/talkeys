using System.Diagnostics;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text.Json;

namespace Talkeys;

/// GitHub 릴리스에서 win-v로 시작하는 새 윈도우 버전을 찾아, 설치 파일을 받아 검증한 뒤 조용히 설치하고 다시 켠다.
/// 설치 파일이 진짜인지는 GitHub가 릴리스 파일마다 알려 주는 SHA-256으로 확인한다.
static class Updater
{
    const string ReleasesApi = "https://api.github.com/repos/cloud9209/talkeys/releases?per_page=30";
    public const string ReleasesPage = "https://github.com/cloud9209/talkeys/releases";

    public sealed record Release(Version Version, string Tag, string SetupUrl, string Sha256);

    public static Version Current
    {
        get
        {
            var v = typeof(Updater).Assembly.GetName().Version ?? new Version(0, 0, 0);
            return new Version(v.Major, v.Minor, Math.Max(0, v.Build));
        }
    }

    /// 설치 프로그램으로 설치한 자리에서 돌고 있는지. zip으로 푼 경우에는 알리기만 한다.
    public static bool IsInstalled
    {
        get
        {
            var installDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", "Talkeys");
            return Path.GetFullPath(AppContext.BaseDirectory).TrimEnd('\\')
                .Equals(Path.GetFullPath(installDir).TrimEnd('\\'), StringComparison.OrdinalIgnoreCase);
        }
    }

    static HttpClient NewClient(TimeSpan timeout)
    {
        var client = new HttpClient { Timeout = timeout };
        client.DefaultRequestHeaders.UserAgent.Add(new ProductInfoHeaderValue("Talkeys-Windows", Current.ToString()));
        client.DefaultRequestHeaders.Accept.ParseAdd("application/vnd.github+json");
        return client;
    }

    /// 지금보다 새 버전이 있으면 돌려준다.
    public static async Task<Release?> FindNewerAsync()
    {
        using var client = NewClient(TimeSpan.FromSeconds(20));
        using var json = JsonDocument.Parse(await client.GetStringAsync(ReleasesApi));
        Release? best = null;
        foreach (var release in json.RootElement.EnumerateArray())
        {
            if (release.GetProperty("draft").GetBoolean() || release.GetProperty("prerelease").GetBoolean()) continue;
            var tag = release.GetProperty("tag_name").GetString() ?? "";
            if (!tag.StartsWith("win-v") || !Version.TryParse(tag["win-v".Length..], out var version)) continue;
            if (version <= Current || (best != null && version <= best.Version)) continue;
            foreach (var asset in release.GetProperty("assets").EnumerateArray())
            {
                var name = asset.GetProperty("name").GetString() ?? "";
                var digest = asset.TryGetProperty("digest", out var d) ? d.GetString() ?? "" : "";
                if (name.StartsWith("Talkeys-Setup-") && name.EndsWith(".exe") && digest.StartsWith("sha256:"))
                {
                    best = new Release(version, tag, asset.GetProperty("browser_download_url").GetString()!, digest["sha256:".Length..]);
                    break;
                }
            }
        }
        return best;
    }

    /// 설치 파일을 받아 SHA-256을 확인한다. 맞지 않으면 지우고 실패로 본다.
    public static async Task<string> DownloadAsync(Release release)
    {
        var dir = Path.Combine(Path.GetTempPath(), "Talkeys-Update");
        Directory.CreateDirectory(dir);
        var path = Path.Combine(dir, $"Talkeys-Setup-{release.Version}.exe");
        using var client = NewClient(TimeSpan.FromMinutes(10));
        client.DefaultRequestHeaders.Accept.Clear();
        await using (var source = await client.GetStreamAsync(release.SetupUrl))
        await using (var file = File.Create(path))
            await source.CopyToAsync(file);
        string actual;
        await using (var file = File.OpenRead(path))
            actual = Convert.ToHexString(await SHA256.HashDataAsync(file)).ToLowerInvariant();
        if (actual != release.Sha256.ToLowerInvariant())
        {
            File.Delete(path);
            throw new InvalidDataException($"SHA-256 mismatch: expected {release.Sha256}, got {actual}");
        }
        return path;
    }

    /// 설치 파일을 조용히 실행한다. 설치 프로그램이 Talkeys를 닫고 바꾼 뒤 다시 켠다(/RELAUNCH=1).
    public static void LaunchInstaller(string path)
    {
        Process.Start(new ProcessStartInfo(path, "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /CLOSEAPPLICATIONS /RELAUNCH=1")
        {
            UseShellExecute = false,
        });
    }
}
