using System.Globalization;

namespace Talkeys;

/// 한국어 윈도우면 한국어, 아니면 영어.
static class S
{
    static readonly bool Ko = CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "ko";
    static string T(string ko, string en) => Ko ? ko : en;

    public static string Ready(string shortcut) => T($"준비됨 · {shortcut}로 받아적기", $"Ready · press {shortcut} to dictate");
    public static string Listening => T("듣는 중… (다시 누르거나 Esc로 끝내기)", "Listening… (press again or Esc to stop)");
    public static string Finishing => T("마무리하는 중…", "Finishing…");
    public static string Preparing => T("준비하는 중…", "Getting ready…");
    public static string Downloading(int percent) => T($"음성 인식 모델 내려받는 중… {percent}%", $"Downloading speech model… {percent}%");
    public static string Failed(string reason) => T($"문제가 생겼어요: {reason}", $"Something went wrong: {reason}");
    public static string Shortcut => T("단축키", "Shortcut");
    public static string DoubleTap(string key) => T($"{key} 두 번", $"Double-tap {key}");
    public static string LightMode => T("가볍게 받아적기 (말이 끊길 때만 적기)", "Light Mode (Type Only After Each Pause)");
    public static string StartWithWindows => T("Windows 시작 시 실행", "Start with Windows");
    public static string CheckForUpdates => T("업데이트 확인…", "Check for Updates…");
    public static string UpToDate(string version) => T($"최신 버전이에요 ({version})", $"You're up to date ({version})");
    public static string UpdateAvailableManual(string version) => T($"새 버전 {version}이 나왔어요. GitHub에서 받아 설치해 주세요.", $"Talkeys {version} is available. Download it from GitHub.");
    public static string UpdateFailed => T("업데이트를 확인하지 못했어요. 인터넷 연결을 확인해 주세요.", "Couldn't check for updates. Check your internet connection.");
    public static string Updating => T("새 버전으로 바꾸는 중… 잠시 뒤 다시 켜져요.", "Updating… Talkeys will restart in a moment.");
    public static string OpenLog => T("기록 파일 열기", "Open Log File");
    public static string Website => T("Talkeys 웹사이트", "Talkeys Website");
    public static string Quit => T("종료", "Quit");
    public static string WelcomeTitle => "Talkeys";
    public static string Welcome(string shortcut) => T(
        $"Talkeys가 작업 표시줄 알림 영역에서 실행 중이에요.\n\n글을 쓸 칸을 누르고 {shortcut}을(를) 누른 뒤 말하면 바로 적어요. 다시 누르거나 Esc를 누르면 끝나요.\n\n처음 한 번은 음성 인식 모델(약 470MB)을 내려받아요. 그다음부터는 인터넷 없이 내 PC 안에서만 동작해요.",
        $"Talkeys is running in the notification area.\n\nClick into any text field, press {shortcut}, and speak — your words are typed as you talk. Press it again or Esc to stop.\n\nThe first run downloads the speech model (about 470MB). After that everything runs offline on your PC.");
}
