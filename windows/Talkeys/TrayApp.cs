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
    /// 처음에는 켜고 20초 뒤, 그다음부터 6시간마다 새 버전을 찾는다.
    readonly System.Windows.Forms.Timer updateTimer = new() { Interval = 20 * 1000 };
    /// 받아 두고 검증까지 끝난 설치 파일. 받아적기를 쉬고 있을 때 설치한다.
    string? pendingInstaller;
    bool checkingUpdate;
    DateTime lastDictationEnd = DateTime.MinValue;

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
        menu.Items.Add(new ToolStripMenuItem($"Talkeys {Updater.Current}") { Enabled = false });
        menu.Items.Add(S.CheckForUpdates, null, (_, _) => _ = CheckForUpdatesAsync(manual: true));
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

        updateTimer.Tick += (_, _) =>
        {
            updateTimer.Interval = 6 * 60 * 60 * 1000;
            if (pendingInstaller != null) TryInstallPendingUpdate();
            else _ = CheckForUpdatesAsync(manual: false);
        };
        updateTimer.Start();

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
            lastDictationEnd = DateTime.Now;
            if (pendingInstaller != null) { updateTimer.Stop(); updateTimer.Interval = 35 * 1000; updateTimer.Start(); }
        }
    }

    async Task CheckForUpdatesAsync(bool manual)
    {
        if (checkingUpdate) return;
        if (pendingInstaller != null) { if (manual) TryInstallPendingUpdate(force: true); return; }
        checkingUpdate = true;
        try
        {
            var release = await Updater.FindNewerAsync();
            if (release == null)
            {
                Log.Write($"업데이트 확인: 최신 버전 {Updater.Current}");
                if (manual) tray.ShowBalloonTip(5000, "Talkeys", S.UpToDate(Updater.Current.ToString()), ToolTipIcon.None);
                return;
            }
            Log.Write($"새 버전 발견 {release.Version} (지금 {Updater.Current})");
            if (!Updater.IsInstalled)
            {
                tray.ShowBalloonTip(10_000, "Talkeys", S.UpdateAvailableManual(release.Version.ToString()), ToolTipIcon.None);
                return;
            }
            var path = await Updater.DownloadAsync(release);
            Log.Write($"새 버전 받고 SHA-256 확인 {path}");
            pendingInstaller = path;
            TryInstallPendingUpdate(force: manual);
        }
        catch (Exception error)
        {
            Log.Write($"업데이트 확인 실패 {error.Message}");
            if (manual) tray.ShowBalloonTip(5000, "Talkeys", S.UpdateFailed, ToolTipIcon.None);
        }
        finally { checkingUpdate = false; }
    }

    /// 받아적는 중이거나 방금 끝냈으면(30초 안) 미뤘다가 다시 본다.
    void TryInstallPendingUpdate(bool force = false)
    {
        if (pendingInstaller == null) return;
        bool busy = state is State.Listening or State.Finishing || session != null;
        bool recent = (DateTime.Now - lastDictationEnd).TotalSeconds < 30;
        if (busy || (!force && recent))
        {
            Log.Write("받아적는 중이라 업데이트 설치를 미룸");
            updateTimer.Stop(); updateTimer.Interval = 35 * 1000; updateTimer.Start();
            return;
        }
        Log.Write($"업데이트 설치 시작 {pendingInstaller}");
        tray.ShowBalloonTip(3000, "Talkeys", S.Updating, ToolTipIcon.None);
        try
        {
            Updater.LaunchInstaller(pendingInstaller);
            ExitThread();
        }
        catch (Exception error)
        {
            Log.Write($"업데이트 설치 실행 실패 {error.Message}");
            pendingInstaller = null;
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
