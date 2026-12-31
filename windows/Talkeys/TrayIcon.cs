using System.Drawing;
using System.Drawing.Drawing2D;
using Microsoft.Win32;

namespace Talkeys;

/// 알림 영역 아이콘. 맥 메뉴 막대 로고와 같은 네 개의 사선을 그린다. 작업 표시줄이 밝으면 검게, 어두우면 희게.
static class TrayIcon
{
    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern bool DestroyIcon(IntPtr handle);

    public enum Look { Idle, Dimmed, Recording }

    public static Icon Draw(Look look)
    {
        int size = Math.Max(16, SystemInformation.SmallIconSize.Width);
        using var bitmap = new Bitmap(size, size);
        using (var g = Graphics.FromImage(bitmap))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            var baseColor = TaskbarIsLight() ? Color.FromArgb(39, 43, 51) : Color.White;
            var color = look switch
            {
                Look.Recording => Color.FromArgb(255, 69, 58),
                Look.Dimmed => Color.FromArgb(110, baseColor),
                _ => baseColor,
            };
            float scale = size / 16f;
            using var pen = new Pen(color, 1.6f * scale) { StartCap = LineCap.Round, EndCap = LineCap.Round };
            void Line(float x1, float y1, float x2, float y2) => g.DrawLine(pen, x1 * scale, y1 * scale, x2 * scale, y2 * scale);
            Line(2.5f, 6.5f, 6.5f, 2.5f);
            Line(3f, 11f, 11f, 3f);
            Line(8.5f, 10.5f, 10.5f, 8.5f);
            Line(10f, 14f, 14f, 10f);
        }
        var handle = bitmap.GetHicon();
        var icon = (Icon)Icon.FromHandle(handle).Clone();
        DestroyIcon(handle);
        return icon;
    }

    static bool TaskbarIsLight()
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
            return key?.GetValue("SystemUsesLightTheme") is int value && value == 1;
        }
        catch { return false; }
    }
}

/// Windows 시작 시 실행 (HKCU Run).
static class StartWithWindows
{
    const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    public static bool IsOn
    {
        get { using var key = Registry.CurrentUser.OpenSubKey(RunKey); return key?.GetValue("Talkeys") != null; }
        set
        {
            using var key = Registry.CurrentUser.CreateSubKey(RunKey);
            if (value) key.SetValue("Talkeys", $"\"{Environment.ProcessPath}\"");
            else key.DeleteValue("Talkeys", false);
        }
    }
}
