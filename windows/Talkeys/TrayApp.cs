using System.Diagnostics;

namespace Talkeys;

/// 알림 영역에서 도는 앱 본체. 단축키로 받아적기를 켜고 끄고, 글자를 포커스된 칸에 적는다.
sealed class TrayApp : ApplicationContext
{
    enum State { Preparing, Ready, Listening, Finishing, Failed }

    readonly Settings settings = Settings.Load();
    readonly SpeechServer server = new();
    readonly NotifyIcon tray = new();
    readonly ToolStripMenuItem stateItem = new() { Enabled = false };
    readonly ToolStripMenuItem lightItem = new(S.LightMode);
    readonly ToolStripMenuItem startupItem = new(S.StartWithWindows);
    readonly ToolStripMenuItem shortcutMenu = new(S.Shortcut);
    readonly KeyboardHook hook;
    readonly TextTyper typer = new();
    readonly SynchronizationContext ui;
    readonly System.Windows.Forms.Timer idleTimer = new() { Interval = 10 * 60 * 1000 };

    State state = State.Preparing;
    string statusText = S.Preparing;
    Microphone? microphone;
    DictationSession? session;

    public TrayApp()
    {
        ui = SynchronizationContext.Current ?? new WindowsFormsSynchronizationContext();
        hook = new KeyboardHook(settings.Shortcut);
        hook.DoubleTapped += Toggle;
        hook.EscapePressed += () => { if (state == State.Listening) StopListening(); };

        lightItem.Checked = settings.LightMode;
        lightItem.Click += (_, _) => { settings.LightMode = lightItem.Checked = !lightItem.Checked; settings.Save(); };
        startupItem.Checked = StartWithWindows.IsOn;
        startupItem.Click += (_, _) => { StartWithWindows.IsOn = !StartWithWindows.IsOn; startupItem.Checked = StartWithWindows.IsOn; };
        foreach (var key in Enum.GetValues<DoubleTapKey>())
        {
            var item = new ToolStripMenuItem(Settings.Label(key)) { Tag = key };
            item.Click += (_, _) => SetShortcut(key);
            shortcutMenu.DropDownItems.Add(item);
        }

        var menu = new ContextMenuStrip();
        menu.Items.Add(stateItem);
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add(shortcutMenu);
        menu.Items.Add(lightItem);
        menu.Items.Add(startupItem);
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add(S.OpenLog, null, (_, _) => Open(Log.Path));
        menu.Items.Add(S.Website, null, (_, _) => Open("https://github.com/cloud9209/talkeys"));
        menu.Items.Add(S.Quit, null, (_, _) => ExitThread());
        menu.Opening += (_, _) => RefreshMenu();
        tray.ContextMenuStrip = menu;
        tray.MouseClick += (_, e) => { if (e.Button == MouseButtons.Left) Toggle(); };
        tray.Visible = true;

        idleTimer.Tick += (_, _) =>
        {
            idleTimer.Stop();
            if (state == State.Ready && server.IsRunning) { Log.Write("한동안 쓰지 않아 음성 인식 서버를 끔"); server.Dispose(); }
        };

        Render();
        Log.Write($"Talkeys Windows 시작 {Application.ProductVersion}");
        _ = PrepareAsync();
    }

    async Task PrepareAsync()
    {
        SetState(State.Preparing, S.Preparing);
        try
        {
            if (!settings.WelcomeShown)
            {
                settings.WelcomeShown = true;
                settings.Save();
                tray.ShowBalloonTip(10_000, S.WelcomeTitle, S.Welcome(Settings.Label(settings.Shortcut)), ToolTipIcon.None);
            }
            if (!SpeechServer.IsModelDownloaded)
                await server.DownloadModelAsync(p => ui.Post(_ => SetState(State.Preparing, S.Downloading(p)), null));
            await server.EnsureStartedAsync();
            // 첫 요청이 느리지 않도록 조용한 0.5초로 한 번 데운다.
            var warm = Stopwatch.StartNew();
            await server.TranscribeAsync(new float[8000]);
            Log.Write($"예열 {warm.Elapsed.TotalSeconds:F2}초");
            SetState(State.Ready, S.Ready(Settings.Label(settings.Shortcut)));
            idleTimer.Start();
        }
        catch (Exception error)
        {
            Log.Write($"준비 실패 {error}");
            SetState(State.Failed, S.Failed(error.Message));
            Sounds.Error();
        }
    }

    void Toggle()
    {
        switch (state)
        {
            case State.Ready: StartListening(); break;
            case State.Listening: StopListening(); break;
            case State.Failed: _ = PrepareAsync(); break;
        }
    }

    void StartListening()
    {
        idleTimer.Stop();
        typer.Reset();
        var current = session = new DictationSession(server, settings.LightMode);
        current.Updated += (text, isFinal) => ui.Post(_ => OnUpdate(current, text, isFinal), null);
        microphone = new Microphone();
        microphone.Samples += chunk => current.Append(chunk);
        try { microphone.Start(); }
        catch (Exception error)
        {
            Log.Write($"마이크 시작 실패 {error.Message}");
            microphone.Dispose(); microphone = null; session = null;
            Sounds.Error();
            SetState(State.Ready, S.Failed(error.Message));
            return;
        }
        Sounds.Start();
        hook.CaptureEscape = true;
        SetState(State.Listening, S.Listening);
        Log.Write("받아적기 시작");
        _ = Task.Run(async () =>
        {
            try { await server.EnsureStartedAsync(); }
            catch (Exception error) { Log.Write($"서버 시작 실패 {error.Message}"); }
            await current.RunAsync();
        });
    }

    void StopListening()
    {
        hook.CaptureEscape = false;
        microphone?.Stop();
        microphone = null;
        session?.FinishInput();
        Sounds.Stop();
        SetState(State.Finishing, S.Finishing);
        Log.Write("받아적기 끝내는 중");
    }

    void OnUpdate(DictationSession from, string text, bool isFinal)
    {
        if (from != session) return;
        typer.Update(text);
        if (isFinal)
        {
            session = null;
            if (state == State.Listening) { hook.CaptureEscape = false; microphone?.Stop(); microphone = null; }
            Log.Write($"받아적기 끝 글자 {text.Length}개");
            SetState(State.Ready, S.Ready(Settings.Label(settings.Shortcut)));
            idleTimer.Start();
        }
    }

    void SetShortcut(DoubleTapKey key)
    {
        settings.Shortcut = key;
        settings.Save();
        hook.Key = key;
        if (state == State.Ready) SetState(State.Ready, S.Ready(Settings.Label(key)));
    }

    void SetState(State newState, string text)
    {
        state = newState;
        statusText = text;
        Render();
    }

    void Render()
    {
        var look = state switch
        {
            State.Listening => TrayIcon.Look.Recording,
            State.Ready => TrayIcon.Look.Idle,
            _ => TrayIcon.Look.Dimmed,
        };
        var old = tray.Icon;
        tray.Icon = TrayIcon.Draw(look);
        old?.Dispose();
        var tip = "Talkeys · " + statusText;
        tray.Text = tip.Length > 127 ? tip[..127] : tip;
        stateItem.Text = statusText;
    }

    void RefreshMenu()
    {
        stateItem.Text = statusText;
        foreach (ToolStripMenuItem item in shortcutMenu.DropDownItems)
            item.Checked = (DoubleTapKey)item.Tag! == settings.Shortcut;
        startupItem.Checked = StartWithWindows.IsOn;
    }

    static void Open(string target)
    {
        try { Process.Start(new ProcessStartInfo(target) { UseShellExecute = true }); } catch { }
    }

    protected override void ExitThreadCore()
    {
        tray.Visible = false;
        microphone?.Dispose();
        hook.Dispose();
        server.Dispose();
        tray.Dispose();
        base.ExitThreadCore();
    }
}
