import AppKit
@preconcurrency import AVFoundation
import Foundation

// 실행 방법
//   Talkeys                                         메뉴 막대 앱으로 실행. Option+V로 받아적기 모드를 켜고 끈다.
//   Talkeys --selftest <음성파일> [--engine qwen3|qwen3-0.6b|cohere-2b|cohere-nano|apple]  마이크와 입력창 없이 엔진과 입력창 갱신 로직만 점검한다.

/// 고를 수 있는 엔진 종류.
enum EngineKind: String, CaseIterable {
    case qwen3
    /// 2026-12-02 메모리 비교용으로 추가. speech-server에는 0.6B가 4-bit로만 있다.
    case qwen3Small = "qwen3-0.6b"
    /// 2026-12-31 시몬이 Qwen과 직접 써 보며 비교하려고 추가. 앱 안에서 MLX로 돌린다 (speech-swift, 8-bit 모델).
    case cohere = "cohere-2b"
    case cohereNano = "cohere-nano"
    case apple

    static let userDefaultsKey = "engineKind"

    static var saved: EngineKind {
        UserDefaults.standard.string(forKey: userDefaultsKey).flatMap(EngineKind.init(rawValue:)) ?? .standard
    }

    /// 처음 설치한 사람이 쓰는 엔진. 2026-12-31 시몬이 Nano로 받아적어 보고 "나쁘지 않은데"라고 해서 정했다.
    /// 앱 안에서 돌아 따로 설치할 것이 없고, 메모리를 가장 적게 쓴다.
    static let standard = EngineKind.cohereNano

    /// Qwen은 Homebrew로 따로 설치한 speech-server가 있어야 쓸 수 있다.
    var isAvailable: Bool {
        switch self {
        case .qwen3, .qwen3Small: return FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/speech-server")
        case .cohere, .cohereNano, .apple: return true
        }
    }

    var menuTitle: String {
        switch self {
        case .qwen3: return L("Qwen3-ASR 1.7B (정확, 메모리 약 2.5~3GB)")
        case .qwen3Small: return L("Qwen3-ASR 0.6B (가벼움, 메모리 약 0.85GB)")
        case .cohere: return L("Cohere Transcribe 2 2B (더 정확, 메모리 약 3GB)")
        case .cohereNano: return L("Cohere Transcribe 2 Nano (기본, 가벼움, 메모리 약 1GB)")
        case .apple: return L("Apple 내장 (SpeechTranscriber)")
        }
    }

    func makeEngine() -> TranscriptionEngine {
        switch self {
        case .qwen3: return LocalServerEngine(backend: .qwen3(modelName: "qwen3-1.7b"), displayName: "Qwen3-ASR 1.7B")
        case .qwen3Small: return LocalServerEngine(backend: .qwen3(modelName: "qwen3-0.6b"), displayName: "Qwen3-ASR 0.6B")
        case .cohere:
            return LocalServerEngine(backend: .cohere(modelId: "aufklarer/Cohere-Transcribe-2-2B-MLX-8bit"),
                                     displayName: "Cohere 2B")
        case .cohereNano:
            return LocalServerEngine(backend: .cohere(modelId: "aufklarer/Cohere-Transcribe-2-Nano-MLX-8bit"),
                                     displayName: "Cohere Nano")
        case .apple: return AppleSpeechEngine()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var engineKind = EngineKind.saved
    private var engine: TranscriptionEngine
    private var controller: DictationController
    private var statusItem: NSStatusItem?
    private let indicator = DictationIndicator()
    private let stateMenuItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let toggleMenuItem = NSMenuItem(title: "", action: #selector(toggleDictation), keyEquivalent: "")
    private var engineMenuItems: [EngineKind: NSMenuItem] = [:]
    private var shutdownDelayMenuItems: [ServerShutdownDelay: NSMenuItem] = [:]
    private var interimMenuItems: [InterimTranscription: NSMenuItem] = [:]
    /// 마이크 목록. 열 때마다 연결된 장치를 다시 읽는다.
    private let microphoneMenu = NSMenu()
    private var indicatorStyle = IndicatorStyle.saved
    private var indicatorStyleMenuItems: [IndicatorStyle: NSMenuItem] = [:]
    private let soundPlayer = SoundEffectPlayer()
    private var soundThemeMenuItems: [SoundTheme: NSMenuItem] = [:]
    private var soundVolumeMenuItems: [SoundVolume: NSMenuItem] = [:]
    private var activationShortcut = ActivationShortcut.saved
    private let shortcutMenu = NSMenu()
    private var shortcutRecorder: ShortcutRecorderWindow?

    /// 받아적기를 켜고 끄는 단축키. 설정에 따라 둘 중 하나만 쓴다.
    private var activationDoubleTapDetector: ModifierDoubleTapDetector?
    private var activationKeyComboTap: KeyEventTapHotKey?
    /// esc. 받아적는 중에만 가로챈다. 다른 때는 앞 앱에 그대로 전달된다.
    private var escapeEventTap: KeyEventTapHotKey?
    /// 받아적는 중 Return을 누르면 그때까지 적은 글자를 보낸 것으로 본다.
    private var returnKeyObserver: ReturnKeyObserver?
    private var accessibilityPollTimer: Timer?
    private var lastShortcutPressTime = Date.distantPast
    private var previousState: DictationState?
    /// 메뉴 막대 막대 높이에 쓰는, 부드럽게 다듬은 말소리 크기.
    private var smoothedInputLevel: Float = 0
    /// 받아적는 동안 글자가 들어가는 자리 옆에 띄우는 표시.
    private let caretIndicator = CaretIndicator()
    private let electronAccessibility = ElectronAccessibilitySession()
    private var caretTrackingTimer: Timer?
    /// 같은 결과를 로그에 반복해 남기지 않으려고 기억한다.
    private var lastCaretLog: String?
    /// 마지막으로 찾은 캐럿. 앱이 잠깐 캐럿 대신 입력창만 알려줘도 표시가 모서리로 튀지 않게 쓴다.
    private var lastCaret: (rect: NSRect, time: CFTimeInterval)?
    private var lastLevelIconDrawTime: CFTimeInterval = 0

    override init() {
        let engine = EngineKind.saved.makeEngine()
        self.engine = engine
        self.controller = DictationController(engine: engine)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppLog.write("앱 시작 엔진=\(engineKind.rawValue)")
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        stateMenuItem.isEnabled = false
        toggleMenuItem.target = self
        menu.addItem(stateMenuItem)
        menu.addItem(toggleMenuItem)
        menu.addItem(.separator())

        let shortcutItem = NSMenuItem(title: L("단축키"), action: nil, keyEquivalent: "")
        shortcutItem.submenu = shortcutMenu
        menu.addItem(shortcutItem)
        rebuildShortcutMenu()

        microphoneMenu.delegate = self
        let microphoneItem = NSMenuItem(title: L("마이크"), action: nil, keyEquivalent: "")
        microphoneItem.submenu = microphoneMenu
        menu.addItem(microphoneItem)
        rebuildMicrophoneMenu()

        let soundMenu = NSMenu()
        for theme in SoundTheme.allCases {
            let item = NSMenuItem(title: theme.menuTitle, action: #selector(selectSoundTheme(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = theme.rawValue
            soundMenu.addItem(item)
            soundThemeMenuItems[theme] = item
        }
        soundMenu.addItem(.separator())
        let volumeHeader = NSMenuItem(title: L("크기"), action: nil, keyEquivalent: "")
        volumeHeader.isEnabled = false
        soundMenu.addItem(volumeHeader)
        for volume in SoundVolume.allCases {
            let item = NSMenuItem(title: volume.menuTitle, action: #selector(selectSoundVolume(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = volume.rawValue
            soundMenu.addItem(item)
            soundVolumeMenuItems[volume] = item
        }
        let soundItem = NSMenuItem(title: L("효과음"), action: nil, keyEquivalent: "")
        soundItem.submenu = soundMenu
        menu.addItem(soundItem)
        updateSoundMenuChecks()

        let styleMenu = NSMenu()
        for style in IndicatorStyle.allCases {
            let item = NSMenuItem(title: style.menuTitle, action: #selector(selectIndicatorStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = style.rawValue
            item.state = style == indicatorStyle ? .on : .off
            styleMenu.addItem(item)
            indicatorStyleMenuItems[style] = item
        }
        let styleItem = NSMenuItem(title: L("받아적는 중 표시 색"), action: nil, keyEquivalent: "")
        styleItem.submenu = styleMenu
        menu.addItem(styleItem)

        let engineMenu = NSMenu()
        for kind in EngineKind.allCases {
            let title = kind.isAvailable ? kind.menuTitle : L("%@ - brew install speech 필요", kind.menuTitle)
            let item = NSMenuItem(title: title, action: kind.isAvailable ? #selector(selectEngine(_:)) : nil, keyEquivalent: "")
            item.isEnabled = kind.isAvailable
            item.target = self
            item.representedObject = kind.rawValue
            engineMenu.addItem(item)
            engineMenuItems[kind] = item
        }
        engineMenu.addItem(.separator())
        let shutdownHeader = NSMenuItem(title: L("쓰지 않을 때 음성 서버 끄기 (Qwen, Cohere)"), action: nil, keyEquivalent: "")
        shutdownHeader.isEnabled = false
        engineMenu.addItem(shutdownHeader)
        for delay in ServerShutdownDelay.allCases {
            let item = NSMenuItem(title: delay.menuTitle, action: #selector(selectShutdownDelay(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = delay.rawValue
            item.state = delay == ServerShutdownDelay.saved ? .on : .off
            engineMenu.addItem(item)
            shutdownDelayMenuItems[delay] = item
        }
        engineMenu.addItem(.separator())
        let interimHeader = NSMenuItem(title: L("말하는 도중 글자 보기 (Qwen, Cohere)"), action: nil, keyEquivalent: "")
        interimHeader.isEnabled = false
        engineMenu.addItem(interimHeader)
        for mode in InterimTranscription.allCases {
            let item = NSMenuItem(title: mode.menuTitle, action: #selector(selectInterimTranscription(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = mode == InterimTranscription.saved ? .on : .off
            engineMenu.addItem(item)
            interimMenuItems[mode] = item
        }
        let engineItem = NSMenuItem(title: L("엔진"), action: nil, keyEquivalent: "")
        engineItem.submenu = engineMenu
        menu.addItem(engineItem)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: L("Talkeys 종료"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
        self.statusItem = statusItem

        AppLog.write("효과음 \(soundPlayer.theme.rawValue) \(soundPlayer.loadedDescription) 준비, 단축키 \(activationShortcut.label)")
        showWelcomeIfFirstLaunch()
        registerShortcuts()
        attachController()
        downloadModelIfNeeded()
    }

    // MARK: 처음 실행

    private static let welcomeShownKey = "welcomeShown"

    /// 처음 실행할 때 쓰는 법과 필요한 권한을 한 번 알려준다.
    private func showWelcomeIfFirstLaunch() {
        guard !UserDefaults.standard.bool(forKey: Self.welcomeShownKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.welcomeShownKey)
        let alert = NSAlert()
        alert.messageText = L("Talkeys에 오신 것을 환영합니다")
        alert.informativeText = L("""
        %1$@ 누르고 말하면, 지금 커서가 있는 입력창에 바로 적힙니다. 다시 %1$@ 누르거나 esc를 누르면 끝납니다.

        다른 앱의 입력창에 글자를 넣으려면 두 가지 허용이 필요합니다.
        · 손쉬운 사용: 다음 창에서 시스템 설정을 열어 Talkeys를 켜 주세요.
        · 마이크: 처음 받아적을 때 묻습니다.

        음성 인식은 이 맥 안에서만 일어나고, 소리는 밖으로 나가지 않습니다. 처음 한 번 음성 모델(약 570MB)을 내려받습니다. 진행 상황은 메뉴 막대 아이콘에서 볼 수 있습니다.

        단축키와 엔진은 메뉴 막대 아이콘에서 바꿀 수 있습니다.
        """, activationShortcut.label)
        alert.addButton(withTitle: L("시작하기"))
        NSApp.activate()
        alert.runModal()
    }

    /// 처음 실행했거나 엔진을 바꿨을 때, 받아적기 전에 모델을 미리 내려받는다. 진행 상황은 메뉴 맨 위에 보인다.
    private func downloadModelIfNeeded() {
        guard let engine = engine as? LocalServerEngine, engine.needsModelDownload else { return }
        let name = engine.displayName
        stateMenuItem.title = L("%@ 모델 내려받는 중", name)
        Task { [weak self] in
            do {
                try await engine.downloadModel { progress in
                    Task { @MainActor in
                        guard let self, self.engine === engine else { return }
                        self.stateMenuItem.title = L("%@ 모델 내려받는 중 %ld%%", name, Int(progress * 100))
                    }
                }
                AppLog.write("\(name) 모델 내려받기 끝")
                await MainActor.run {
                    guard let self, self.engine === engine else { return }
                    self.render(self.controller.state)
                }
            } catch {
                AppLog.write("\(name) 모델 내려받기 실패 \(error)")
                await MainActor.run {
                    guard let self, self.engine === engine else { return }
                    self.stateMenuItem.title = L("모델을 내려받지 못했습니다. 인터넷 연결을 확인해 주세요")
                }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppLog.write("앱 종료")
        stopCaretTracking()
        (engine as? LocalServerEngine)?.stopServerIfStartedByApp()
    }

    // MARK: 단축키

    /// 단축키는 모두 키보드 이벤트를 지켜보는 방식이라 손쉬운 사용 권한이 있어야 한다.
    /// 권한이 없으면 메뉴의 받아적기 시작으로 권한 안내를 띄우고, 권한이 생기는 대로 건다.
    private func registerShortcuts() {
        if FocusedTextInserter.hasAccessibilityPermission(promptIfMissing: true) {
            installKeyWatchers()
            return
        }
        AppLog.write("손쉬운 사용 권한 없음. 허용을 기다리는 중")
        accessibilityPollTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, FocusedTextInserter.hasAccessibilityPermission(promptIfMissing: false) else { return }
                self.accessibilityPollTimer?.invalidate()
                self.accessibilityPollTimer = nil
                AppLog.write("손쉬운 사용 권한 확인됨")
                self.installKeyWatchers()
            }
        }
    }

    private func installKeyWatchers() {
        installActivationShortcut()

        // 이벤트 가로채기 콜백은 메인 런루프에서 불리므로 상태를 바로 읽어도 된다.
        escapeEventTap = KeyEventTapHotKey(
            shortcut: .escape,
            isActive: { [weak self] in MainActor.assumeIsolated { self?.controller.state == .listening } }
        ) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                AppLog.write("esc 눌림 상태=\(self.controller.state)")
                self.controller.finishIfListening()
            }
        }
        AppLog.write("esc로 끝내기 \(escapeEventTap == nil ? "준비 실패" : "준비 완료")")

        returnKeyObserver = ReturnKeyObserver { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                switch self.controller.state {
                case .listening, .finishing:
                    AppLog.write("Return 눌림. 지금까지 적은 글자는 보낸 것으로 봄")
                    self.controller.markFieldSubmitted()
                default:
                    break
                }
            }
        }
        AppLog.write("Return 지켜보기 \(returnKeyObserver == nil ? "준비 실패" : "준비 완료")")
    }

    /// 지금 설정된 단축키 하나만 건다. 설정을 바꾸면 다시 부른다.
    private func installActivationShortcut() {
        activationDoubleTapDetector = nil
        activationKeyComboTap = nil
        let shortcut = activationShortcut
        let label = shortcut.label
        switch shortcut {
        case .doubleTap(let modifier):
            activationDoubleTapDetector = ModifierDoubleTapDetector(target: modifier.eventFlag) { [weak self] in
                Task { @MainActor in self?.handleShortcutPress(label) }
            }
            AppLog.write("단축키 \(label) \(activationDoubleTapDetector == nil ? "준비 실패" : "준비 완료")")
        case .keyCombo(let keyCode, let modifiers, _):
            let combo = DictationShortcut(id: 5, keyCode: keyCode, modifiers: modifiers, label: label)
            activationKeyComboTap = KeyEventTapHotKey(shortcut: combo) { [weak self] in
                Task { @MainActor in self?.handleShortcutPress(label) }
            }
            AppLog.write("단축키 \(label) \(activationKeyComboTap == nil ? "준비 실패" : "준비 완료")")
        }
    }

    private func handleShortcutPress(_ label: String) {
        // 같은 키 입력에 두 번 반응해도 한 번만 처리한다.
        let now = Date()
        guard now.timeIntervalSince(lastShortcutPressTime) > 0.3 else { return }
        lastShortcutPressTime = now
        AppLog.write("단축키 \(label) 눌림 상태=\(controller.state)")
        controller.toggle()
    }

    // MARK: 설정 메뉴

    /// 단축키 메뉴. 늘 보이는 선택지에 더해, 직접 지정한 단축키가 있으면 그것도 보여준다.
    private func rebuildShortcutMenu() {
        shortcutMenu.removeAllItems()
        var choices = ActivationShortcut.presets
        if !choices.contains(activationShortcut) { choices.append(activationShortcut) }
        for choice in choices {
            let title = choice == ActivationShortcut.standard ? L("%@ (기본)", choice.label) : choice.label
            let item = NSMenuItem(title: title, action: #selector(selectShortcutPreset(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = choice.storageValue
            item.state = choice == activationShortcut ? .on : .off
            shortcutMenu.addItem(item)
        }
        shortcutMenu.addItem(.separator())
        let recordItem = NSMenuItem(title: L("직접 지정…"), action: #selector(recordShortcut), keyEquivalent: "")
        recordItem.target = self
        shortcutMenu.addItem(recordItem)
        let escItem = NSMenuItem(title: L("받아적는 중에는 esc로도 끝낼 수 있습니다"), action: nil, keyEquivalent: "")
        escItem.isEnabled = false
        shortcutMenu.addItem(escItem)
    }

    @objc private func selectShortcutPreset(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String,
              let shortcut = ActivationShortcut(storageValue: value) else { return }
        applyActivationShortcut(shortcut)
    }

    @objc private func recordShortcut() {
        let recorder = ShortcutRecorderWindow { [weak self] shortcut in
            self?.applyActivationShortcut(shortcut)
        }
        shortcutRecorder = recorder
        recorder.show()
    }

    private func applyActivationShortcut(_ shortcut: ActivationShortcut) {
        activationShortcut = shortcut
        shortcut.save()
        AppLog.write("단축키 변경 \(shortcut.label)")
        if FocusedTextInserter.hasAccessibilityPermission(promptIfMissing: false) {
            installActivationShortcut()
        }
        rebuildShortcutMenu()
        render(controller.state)
    }

    @objc private func selectSoundTheme(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let theme = SoundTheme(rawValue: rawValue) else { return }
        soundPlayer.setTheme(theme)
        updateSoundMenuChecks()
        controller.startSoundGuardSeconds = startSoundGuardSeconds()
        AppLog.write("효과음 변경 \(theme.rawValue) \(soundPlayer.loadedDescription)")
        // 고르면 바로 들어 볼 수 있게 시작음과 끝음을 낸다. 같은 항목을 다시 누르면 다시 들린다.
        soundPlayer.preview()
    }

    @objc private func selectSoundVolume(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let volume = SoundVolume(rawValue: rawValue) else { return }
        soundPlayer.setVolume(volume)
        updateSoundMenuChecks()
        soundPlayer.preview()
    }

    private func updateSoundMenuChecks() {
        for (theme, item) in soundThemeMenuItems { item.state = theme == soundPlayer.theme ? .on : .off }
        for (volume, item) in soundVolumeMenuItems { item.state = volume == soundPlayer.volume ? .on : .off }
    }

    /// 시작음이 끝날 때까지 마이크 소리를 버린다. 방 울림을 생각해 조금 더 둔다.
    private func startSoundGuardSeconds() -> CFTimeInterval {
        soundPlayer.startSoundDuration + 0.05
    }

    // MARK: 엔진

    private func attachController() {
        previousState = nil
        controller.startSoundGuardSeconds = startSoundGuardSeconds()
        controller.onStateChange = { [weak self] state in self?.render(state) }
        controller.onInputLevel = { [weak self] level in self?.updateListeningIcon(level: level) }
        render(controller.state)
        for (kind, item) in engineMenuItems {
            item.state = kind == engineKind ? .on : .off
        }
        let controller = self.controller
        Task { await controller.prepareEngine() }
    }

    @objc private func toggleDictation() {
        AppLog.write("메뉴에서 받아적기 전환 상태=\(controller.state)")
        controller.toggle()
    }

    @objc private func selectIndicatorStyle(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let style = IndicatorStyle(rawValue: rawValue) else { return }
        indicatorStyle = style
        UserDefaults.standard.set(style.rawValue, forKey: IndicatorStyle.userDefaultsKey)
        for (candidate, item) in indicatorStyleMenuItems {
            item.state = candidate == style ? .on : .off
        }
        AppLog.write("표시 색 변경 \(style.rawValue)")
    }

    /// 시스템 기본과 연결된 마이크를 보여주고, 고른 것에 체크한다. 고른 마이크가 빠져 있으면 그 사실도 보여준다.
    private func rebuildMicrophoneMenu() {
        microphoneMenu.removeAllItems()
        let saved = MicrophoneSetting.saved
        let devices = AudioInputDevices.all()
        let defaultName = AudioInputDevices.systemDefault()?.name ?? L("알 수 없음")

        let defaultItem = NSMenuItem(title: L("시스템 기본 (지금 %@)", defaultName), action: #selector(selectMicrophone(_:)), keyEquivalent: "")
        defaultItem.target = self
        defaultItem.state = saved == nil ? .on : .off
        microphoneMenu.addItem(defaultItem)
        microphoneMenu.addItem(.separator())
        for device in devices {
            let item = NSMenuItem(title: device.name, action: #selector(selectMicrophone(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = device.uid
            item.state = saved?.uid == device.uid ? .on : .off
            microphoneMenu.addItem(item)
        }
        if let saved, !devices.contains(where: { $0.uid == saved.uid }) {
            let missing = NSMenuItem(title: L("%@ (연결 안 됨, 지금은 시스템 기본 사용)", saved.name), action: nil, keyEquivalent: "")
            missing.state = .on
            missing.isEnabled = false
            microphoneMenu.addItem(missing)
        }
    }

    @objc private func selectMicrophone(_ sender: NSMenuItem) {
        let device = (sender.representedObject as? String).flatMap(AudioInputDevices.find(uid:))
        MicrophoneSetting.save(device)
        AppLog.write("마이크 변경 \(device?.name ?? "시스템 기본")")
        rebuildMicrophoneMenu()
    }

    /// 마이크 메뉴를 열 때마다 연결된 장치를 다시 읽는다.
    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === microphoneMenu { rebuildMicrophoneMenu() }
    }

    @objc private func selectShutdownDelay(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let delay = ServerShutdownDelay(rawValue: rawValue) else { return }
        UserDefaults.standard.set(delay.rawValue, forKey: ServerShutdownDelay.userDefaultsKey)
        for (candidate, item) in shutdownDelayMenuItems { item.state = candidate == delay ? .on : .off }
        AppLog.write("음성 서버 끄기 변경 \(delay.rawValue)")
    }

    @objc private func selectInterimTranscription(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let mode = InterimTranscription(rawValue: rawValue) else { return }
        UserDefaults.standard.set(mode.rawValue, forKey: InterimTranscription.userDefaultsKey)
        for (candidate, item) in interimMenuItems { item.state = candidate == mode ? .on : .off }
        AppLog.write("말하는 도중 글자 보기 변경 \(mode.rawValue)")
    }

    @objc private func selectEngine(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let kind = EngineKind(rawValue: rawValue), kind != engineKind else { return }
        // 받아적는 중에는 엔진을 바꾸지 않는다.
        switch controller.state {
        case .idle, .failed: break
        default: return
        }
        (engine as? LocalServerEngine)?.stopServerIfStartedByApp()
        engineKind = kind
        UserDefaults.standard.set(kind.rawValue, forKey: EngineKind.userDefaultsKey)
        AppLog.write("엔진 변경 \(kind.rawValue)")
        engine = kind.makeEngine()
        controller = DictationController(engine: engine)
        attachController()
        downloadModelIfNeeded()
    }

    // MARK: 상태 표시

    private func render(_ state: DictationState) {
        AppLog.write("상태 \(state)")
        let symbolName: String
        switch state {
        case .preparing:
            symbolName = "mic.badge.plus"
            stateMenuItem.title = L("엔진 준비 중")
            toggleMenuItem.title = L("받아적기 시작 (%@)", activationShortcut.label)
        case .idle:
            symbolName = "mic"
            stateMenuItem.title = L("대기 중")
            toggleMenuItem.title = L("받아적기 시작 (%@)", activationShortcut.label)
        case .starting:
            symbolName = "mic.badge.plus"
            stateMenuItem.title = L("시작하는 중")
            toggleMenuItem.title = L("받아적기 시작 (%@)", activationShortcut.label)
        case .listening:
            symbolName = "mic.fill"
            stateMenuItem.title = L("받아적는 중")
            toggleMenuItem.title = L("받아적기 끝내기 (esc 또는 %@)", activationShortcut.label)
        case .finishing:
            symbolName = "mic.fill"
            stateMenuItem.title = L("마무리하는 중")
            toggleMenuItem.title = L("받아적기 끝내기 (esc 또는 %@)", activationShortcut.label)
        case .failed(let message):
            symbolName = "mic.slash"
            stateMenuItem.title = message
            toggleMenuItem.title = L("받아적기 시작 (%@)", activationShortcut.label)
        }
        let button = statusItem?.button
        smoothedInputLevel = 0
        if state == .listening {
            button?.image = MenuBarIcon.listening(level: 0, time: CACurrentMediaTime(), style: indicatorStyle, placement: .menuBar)
        } else {
            switch state {
            case .idle: button?.image = MenuBarIcon.logo()
            case .preparing, .starting: button?.image = MenuBarIcon.logo(dimmed: true)
            default: button?.image = MenuBarIcon.symbol(symbolName)
            }
        }

        // 화면 아래 표시는 실패했을 때만 쓴다. 받아적는 중에는 메뉴 막대 아이콘, 캐럿 옆 표시, 효과음으로 알린다.
        indicator.render(state)
        switch state {
        case .starting:
            // Electron 앱은 요청해야 입력창 정보를 열어 주므로 마이크가 켜지기 전에 미리 요청한다.
            electronAccessibility.begin(for: NSWorkspace.shared.frontmostApplication)
        case .listening:
            startCaretTracking()
        case .finishing:
            caretTrackingTimer?.invalidate()
            caretTrackingTimer = nil
            caretIndicator.hide()
        case .idle, .failed, .preparing:
            stopCaretTracking()
        }
        playSound(for: state)
        previousState = state
    }

    // MARK: 캐럿 옆 표시

    private func startCaretTracking() {
        lastCaretLog = nil
        lastCaret = nil
        caretIndicator.setLevel(0, time: CACurrentMediaTime(), style: indicatorStyle)
        refreshCaretIndicator()
        caretTrackingTimer?.invalidate()
        caretTrackingTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshCaretIndicator() }
        }
    }

    private func stopCaretTracking() {
        caretTrackingTimer?.invalidate()
        caretTrackingTimer = nil
        caretIndicator.hide()
        electronAccessibility.end()
    }

    /// 글자가 들어가는 자리를 다시 찾아 표시를 옮긴다. 0.1초마다 부른다.
    private func refreshCaretIndicator() {
        guard controller.state == .listening else { return }
        let app = NSWorkspace.shared.frontmostApplication
        let result = TextCaretLocator.locate(in: app)
        let now = CACurrentMediaTime()
        switch result {
        case .caret(let caret):
            lastCaret = (caret, now)
            caretIndicator.show(belowCaret: caret)
        case .field(let field):
            if let lastCaret, now - lastCaret.time < 2,
               field.insetBy(dx: -4, dy: -4).contains(NSPoint(x: lastCaret.rect.minX, y: lastCaret.rect.midY)) {
                caretIndicator.show(belowCaret: lastCaret.rect)
            } else {
                caretIndicator.show(atCornerOf: field)
            }
        case .notTextInput, .unavailable:
            caretIndicator.hide()
        }
        let log = "캐럿 표시 앱=\(app?.localizedName ?? "?") 위치=\(result.kind)"
        if log != lastCaretLog {
            lastCaretLog = log
            AppLog.write(log)
        }
    }

    /// 받아적는 동안 말소리 크기에 맞춰 메뉴 막대 막대를 움직인다. 초당 30번까지만 다시 그린다.
    private func updateListeningIcon(level: Float) {
        guard controller.state == .listening else { return }
        // 소리가 커질 때는 바로 따라가고, 작아질 때는 천천히 내려온다.
        let rate: Float = level > smoothedInputLevel ? 0.6 : 0.2
        smoothedInputLevel += (level - smoothedInputLevel) * rate
        let now = CACurrentMediaTime()
        guard now - lastLevelIconDrawTime >= 1.0 / 30 else { return }
        lastLevelIconDrawTime = now
        statusItem?.button?.image = MenuBarIcon.listening(
            level: smoothedInputLevel, time: now, style: indicatorStyle, placement: .menuBar)
        caretIndicator.setLevel(smoothedInputLevel, time: now, style: indicatorStyle)
    }

    /// 켜질 때, 꺼질 때, 실패했을 때 서로 다른 소리를 낸다.
    private func playSound(for state: DictationState) {
        guard state != previousState else { return }
        switch state {
        // 마이크가 켜지기 전에 울리고, 컨트롤러가 시작음 길이만큼 마이크 소리를 버린다.
        case .starting: soundPlayer.play(.start)
        case .finishing: soundPlayer.play(.stop)
        case .failed: if previousState != nil { soundPlayer.play(.error) }
        case .preparing, .idle, .listening: break
        }
    }
}

// MARK: - 자체 점검

/// 음성 파일을 실제 말하는 속도로 엔진에 넣고, 입력창 대신 메모리 안의 문자열에 같은 갱신 로직을 적용한다.
func runSelfTest(audioPath: String, engineKind: EngineKind) async -> Bool {
    let engine = engineKind.makeEngine()
    defer { (engine as? LocalServerEngine)?.stopServerIfStartedByApp() }
    let clock = ContinuousClock()
    func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }
    do {
        let prepareStart = clock.now
        try await engine.prepare()
        let prepareSeconds = seconds(clock.now - prepareStart)
        let session = try await engine.startSession()

        let file = try AVAudioFile(forReading: URL(fileURLWithPath: audioPath))
        let sourceFormat = file.processingFormat
        guard let sourceBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: AVAudioFrameCount(file.length)),
              let converter = AVAudioConverter(from: sourceFormat, to: session.audioFormat) else {
            print("SELFTEST FAIL 음성 파일을 읽을 수 없습니다")
            return false
        }
        try file.read(into: sourceBuffer)

        let feedStart = clock.now
        // 입력창 역할을 하는 문자열. FocusedTextInserter와 같은 textEdit 함수로 갱신한다.
        let consumer = Task { () -> (field: String, updateTimes: [Double], deletedCharacters: Int, lastUpdate: TranscriptUpdate?) in
            var simulatedField = ""
            var updateTimes: [Double] = []
            var deletedCharacters = 0
            var lastUpdate: TranscriptUpdate?
            for await update in session.updates {
                let target = update.text.precomposedStringWithCanonicalMapping
                let edit = textEdit(from: simulatedField, to: target)
                simulatedField.removeLast(edit.deleteCount)
                simulatedField += edit.insert
                updateTimes.append(seconds(clock.now - feedStart))
                deletedCharacters += edit.deleteCount
                lastUpdate = update
            }
            return (simulatedField, updateTimes, deletedCharacters, lastUpdate)
        }

        // 100ms 분량씩 실제 시간에 맞춰 넣는다.
        let framesPerChunk = AVAudioFrameCount(sourceFormat.sampleRate * 0.1)
        let ratio = session.audioFormat.sampleRate / sourceFormat.sampleRate
        var position: AVAudioFrameCount = 0
        var chunkIndex = 0
        while position < sourceBuffer.frameLength {
            let count = min(framesPerChunk, sourceBuffer.frameLength - position)
            guard let chunk = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: count),
                  let output = AVAudioPCMBuffer(pcmFormat: session.audioFormat, frameCapacity: AVAudioFrameCount(Double(count) * ratio) + 32) else { break }
            chunk.frameLength = count
            for channel in 0..<Int(sourceFormat.channelCount) {
                memcpy(chunk.floatChannelData![channel], sourceBuffer.floatChannelData![channel] + Int(position), Int(count) * MemoryLayout<Float>.size)
            }
            var consumed = false
            var conversionError: NSError?
            converter.convert(to: output, error: &conversionError) { _, status in
                if consumed {
                    status.pointee = .noDataNow
                    return nil
                }
                consumed = true
                status.pointee = .haveData
                return chunk
            }
            chunkIndex += 1
            try await clock.sleep(until: feedStart + .milliseconds(100 * chunkIndex))
            if output.frameLength > 0 { engine.feed(output) }
            position += count
        }
        let inputEndSeconds = seconds(clock.now - feedStart)
        await engine.finishSession()
        let result = await consumer.value

        // 150ms 안에 연달아 온 갱신은 한 묶음으로 본다.
        var burstTimes: [Double] = []
        for time in result.updateTimes where burstTimes.isEmpty || time - (burstTimes.last ?? 0) >= 0.15 {
            burstTimes.append(time)
        }
        let gaps = zip(burstTimes.dropFirst(), burstTimes).map { $0 - $1 }.sorted()
        let medianGap = gaps.isEmpty ? Double.nan : gaps[gaps.count / 2]

        print("engine=\(engine.displayName)")
        print(String(format: "prepare=%.2fs first_update=%.2fs update_bursts=%d median_gap=%.2fs max_gap=%.2fs",
                     prepareSeconds, result.updateTimes.first ?? .nan, burstTimes.count, medianGap, gaps.last ?? .nan))
        print(String(format: "updates=%d deleted_characters=%d input_end=%.2fs last_update=%.2fs tail_after_input_end=%.2fs",
                     result.updateTimes.count, result.deletedCharacters, inputEndSeconds,
                     result.updateTimes.last ?? .nan, (result.updateTimes.last ?? .nan) - inputEndSeconds))
        print("field=\(result.field)")
        guard let lastUpdate = result.lastUpdate, !result.field.isEmpty else {
            print("SELFTEST FAIL 인식 결과가 없습니다")
            return false
        }
        let matches = result.field == lastUpdate.text.precomposedStringWithCanonicalMapping
        print(matches && lastUpdate.isFinal ? "SELFTEST PASS" : "SELFTEST FAIL 입력창 내용이 최종 문장과 다릅니다")
        return matches && lastUpdate.isFinal
    } catch {
        print("SELFTEST FAIL \(error)")
        return false
    }
}

// MARK: - 마이크 점검

/// 마이크마다 1.5초씩 열어서 소리가 들어오는지 센다. 소리는 저장하지 않는다. 결과는 로그에 남긴다.
/// 마이크 권한이 앱에 붙도록 `open -n Talkeys.app --args --miccheck`로 실행한다.
func runMicrophoneCheck() async -> Bool {
    let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    // iPhone 마이크는 열면 iPhone이 연결되므로 점검에서 뺀다.
    let devices: [AudioInputDevice?] = [nil] + AudioInputDevices.all().filter { !$0.name.contains("iPhone") }.map { $0 }
    var allPassed = true
    for device in devices {
        let capture = MicrophoneCapture()
        let counter = MicrophoneCheckCounter()
        do {
            try capture.start(
                targetFormat: targetFormat, device: device,
                onBuffer: { buffer in counter.add(frames: Int(buffer.frameLength)) },
                onLevel: { level in counter.record(level: level) })
            try await Task.sleep(for: .milliseconds(1500))
            capture.stop()
        } catch {
            AppLog.write("마이크 점검 \(device?.name ?? "시스템 기본") 실패 \(error)")
            allPassed = false
            continue
        }
        let result = counter.snapshot()
        let passed = result.frames > 8_000
        allPassed = allPassed && passed
        AppLog.write(String(format: "마이크 점검 %@ %@ 연 장치=%@ 16kHz 프레임=%d 최대 크기=%.2f",
                            device?.name ?? "시스템 기본", passed ? "통과" : "실패", capture.lastInputDescription,
                            result.frames, result.maxLevel))
    }
    return allPassed
}

final class MicrophoneCheckCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var frames = 0
    private var maxLevel: Float = 0
    func add(frames count: Int) { lock.withLock { frames += count } }
    func record(level: Float) { lock.withLock { maxLevel = max(maxLevel, level) } }
    func snapshot() -> (frames: Int, maxLevel: Float) { lock.withLock { (frames, maxLevel) } }
}

// MARK: - 진입점

let arguments = CommandLine.arguments
if arguments.contains("--miccheck") {
    Task {
        let passed = await runMicrophoneCheck()
        AppLog.write("마이크 점검 끝 \(passed ? "모두 통과" : "실패 있음")")
        exit(passed ? 0 : 1)
    }
    dispatchMain()
} else if let flagIndex = arguments.firstIndex(of: "--selftest"), arguments.count > flagIndex + 1 {
    let audioPath = arguments[flagIndex + 1]
    var engineKind = EngineKind.standard
    if let engineFlagIndex = arguments.firstIndex(of: "--engine"), arguments.count > engineFlagIndex + 1,
       let requested = EngineKind(rawValue: arguments[engineFlagIndex + 1]) {
        engineKind = requested
    }
    LocalServerEngine.portOffset = 100
    Task {
        let passed = await runSelfTest(audioPath: audioPath, engineKind: engineKind)
        exit(passed ? 0 : 1)
    }
    dispatchMain()
} else {
    MainActor.assumeIsolated {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        application.run()
    }
}
