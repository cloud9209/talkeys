using System.Diagnostics;
using System.Globalization;
using System.Runtime.InteropServices;

namespace Talkeys;

/// 어느 앱에서든 보조키 두 번 누르기와 Esc를 알아챈다 (저수준 키보드 훅).
sealed class KeyboardHook : IDisposable
{
    const int WH_KEYBOARD_LL = 13;
    const int WM_KEYDOWN = 0x0100, WM_KEYUP = 0x0101, WM_SYSKEYDOWN = 0x0104, WM_SYSKEYUP = 0x0105;
    const int LLKHF_INJECTED = 0x10;
    const int VK_ESCAPE = 0x1B;
    const double MaxPressSeconds = 0.3, MaxGapSeconds = 0.4;

    delegate IntPtr HookProc(int code, IntPtr wParam, IntPtr lParam);
    [StructLayout(LayoutKind.Sequential)]
    struct KBDLLHOOKSTRUCT { public int vkCode, scanCode, flags, time; public IntPtr extra; }

    [DllImport("user32.dll", SetLastError = true)] static extern IntPtr SetWindowsHookEx(int id, HookProc proc, IntPtr module, uint thread);
    [DllImport("user32.dll")] static extern bool UnhookWindowsHookEx(IntPtr hook);
    [DllImport("user32.dll")] static extern IntPtr CallNextHookEx(IntPtr hook, int code, IntPtr wParam, IntPtr lParam);
    [DllImport("kernel32.dll")] static extern IntPtr GetModuleHandle(string? name);

    readonly HookProc proc;
    IntPtr hook;
    public DoubleTapKey Key { get; set; }
    /// Esc를 가로챌지 (받아적는 중에만 켠다).
    public bool CaptureEscape { get; set; }
    public event Action? DoubleTapped;
    public event Action? EscapePressed;

    bool targetDown, dirty;
    long pressStart, lastTapEnd;

    public KeyboardHook(DoubleTapKey key)
    {
        Key = key;
        proc = Callback;
        hook = SetWindowsHookEx(WH_KEYBOARD_LL, proc, GetModuleHandle(null), 0);
        if (hook == IntPtr.Zero) Log.Write($"키보드 훅 설치 실패 {Marshal.GetLastWin32Error()}");
    }

    bool IsTarget(int vk) => Key switch
    {
        DoubleTapKey.Ctrl => vk is 0x11 or 0xA2 or 0xA3,
        DoubleTapKey.Alt => vk is 0x12 or 0xA4 or 0xA5,
        DoubleTapKey.Shift => vk is 0x10 or 0xA0 or 0xA1,
        _ => false,
    };

    IntPtr Callback(int code, IntPtr wParam, IntPtr lParam)
    {
        if (code >= 0)
        {
            var info = Marshal.PtrToStructure<KBDLLHOOKSTRUCT>(lParam);
            if ((info.flags & LLKHF_INJECTED) == 0)
            {
                int message = (int)wParam;
                bool down = message is WM_KEYDOWN or WM_SYSKEYDOWN;
                bool up = message is WM_KEYUP or WM_SYSKEYUP;
                long now = Stopwatch.GetTimestamp();
                if (info.vkCode == VK_ESCAPE && down && CaptureEscape)
                {
                    EscapePressed?.Invoke();
                    return (IntPtr)1;
                }
                if (IsTarget(info.vkCode))
                {
                    if (down && !targetDown) { targetDown = true; dirty = false; pressStart = now; }
                    else if (up && targetDown)
                    {
                        targetDown = false;
                        bool quick = Seconds(pressStart, now) <= MaxPressSeconds && !dirty;
                        if (!quick) lastTapEnd = 0;
                        else if (lastTapEnd != 0 && Seconds(lastTapEnd, pressStart) <= MaxGapSeconds)
                        {
                            lastTapEnd = 0;
                            DoubleTapped?.Invoke();
                        }
                        else lastTapEnd = now;
                    }
                }
                else if (down)
                {
                    // 다른 키가 끼면 두 번 누르기가 아니다 (Ctrl+C 등).
                    dirty = true;
                    lastTapEnd = 0;
                }
            }
        }
        return CallNextHookEx(hook, code, wParam, lParam);
    }

    static double Seconds(long from, long to) => (double)(to - from) / Stopwatch.Frequency;

    public void Dispose()
    {
        if (hook != IntPtr.Zero) UnhookWindowsHookEx(hook);
        hook = IntPtr.Zero;
    }
}

/// 지금 포커스된 칸에 글자를 입력한다. 이미 적은 글과 새 글을 비교해 달라진 끝부분만 지우고 다시 적는다.
sealed class TextTyper
{
    [StructLayout(LayoutKind.Sequential)]
    struct INPUT { public uint type; public InputUnion u; }
    [StructLayout(LayoutKind.Explicit)]
    struct InputUnion { [FieldOffset(0)] public KEYBDINPUT ki; [FieldOffset(0)] public MOUSEINPUT mi; }
    [StructLayout(LayoutKind.Sequential)]
    struct KEYBDINPUT { public ushort wVk, wScan; public uint dwFlags, time; public IntPtr dwExtraInfo; }
    [StructLayout(LayoutKind.Sequential)]
    struct MOUSEINPUT { public int dx, dy; public uint mouseData, dwFlags, time; public IntPtr dwExtraInfo; }
    [DllImport("user32.dll", SetLastError = true)] static extern uint SendInput(uint count, INPUT[] inputs, int size);

    const uint INPUT_KEYBOARD = 1, KEYEVENTF_KEYUP = 0x2, KEYEVENTF_UNICODE = 0x4;
    const ushort VK_BACK = 0x08;

    string typed = "";

    public void Reset() => typed = "";

    public void Update(string text)
    {
        var oldElements = Elements(typed);
        var newElements = Elements(text);
        int common = 0;
        while (common < oldElements.Count && common < newElements.Count && oldElements[common] == newElements[common]) common++;
        int backspaces = oldElements.Count - common;
        var insert = string.Concat(newElements.Skip(common));
        if (backspaces == 0 && insert.Length == 0) return;

        var inputs = new List<INPUT>();
        for (int i = 0; i < backspaces; i++)
        {
            inputs.Add(Key(VK_BACK, '\0', 0));
            inputs.Add(Key(VK_BACK, '\0', KEYEVENTF_KEYUP));
        }
        foreach (char c in insert)
        {
            inputs.Add(Key(0, c, KEYEVENTF_UNICODE));
            inputs.Add(Key(0, c, KEYEVENTF_UNICODE | KEYEVENTF_KEYUP));
        }
        var array = inputs.ToArray();
        uint sent = SendInput((uint)array.Length, array, Marshal.SizeOf<INPUT>());
        if (sent != array.Length) Log.Write($"입력 일부 실패 {sent}/{array.Length} (관리자 권한 앱에는 입력할 수 없어요)");
        typed = text;
    }

    static INPUT Key(ushort vk, char scan, uint flags) => new()
    {
        type = INPUT_KEYBOARD,
        u = new InputUnion { ki = new KEYBDINPUT { wVk = vk, wScan = scan, dwFlags = flags } },
    };

    static List<string> Elements(string text)
    {
        var list = new List<string>();
        var e = StringInfo.GetTextElementEnumerator(text);
        while (e.MoveNext()) list.Add((string)e.Current);
        return list;
    }
}

/// 앱이 갑자기 꺼져도 llama-server가 남지 않도록 같은 작업 개체에 묶는다.
static class ChildProcessJob
{
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr CreateJobObject(IntPtr attrs, string? name);
    [DllImport("kernel32.dll")] static extern bool SetInformationJobObject(IntPtr job, int infoClass, IntPtr info, uint length);
    [DllImport("kernel32.dll")] static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);

    [StructLayout(LayoutKind.Sequential)]
    struct BASIC { public long a, b; public uint LimitFlags; public UIntPtr c, d; public uint e; public UIntPtr f; public uint g, h; }
    [StructLayout(LayoutKind.Sequential)]
    struct IO { public ulong a, b, c, d, e, f; }
    [StructLayout(LayoutKind.Sequential)]
    struct EXTENDED { public BASIC Basic; public IO Io; public UIntPtr p, j, pp, jp; }

    static readonly Lazy<IntPtr> Job = new(() =>
    {
        var job = CreateJobObject(IntPtr.Zero, null);
        var info = new EXTENDED { Basic = new BASIC { LimitFlags = 0x2000 } }; // KILL_ON_JOB_CLOSE
        int size = Marshal.SizeOf<EXTENDED>();
        var ptr = Marshal.AllocHGlobal(size);
        Marshal.StructureToPtr(info, ptr, false);
        SetInformationJobObject(job, 9, ptr, (uint)size);
        Marshal.FreeHGlobal(ptr);
        return job;
    });

    public static void Attach(Process process)
    {
        try { AssignProcessToJobObject(Job.Value, process.Handle); } catch (Exception e) { Log.Write($"작업 개체 연결 실패 {e.Message}"); }
    }
}
