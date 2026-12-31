import AppKit
import Carbon.HIToolbox

/// 두 번 눌러 받아적기를 켜고 끄는 보조키.
enum DoubleTapModifier: String, CaseIterable {
    case command
    case option
    case control

    var symbol: String {
        switch self {
        case .command: return "⌘"
        case .option: return "⌥"
        case .control: return "⌃"
        }
    }

    var eventFlag: CGEventFlags {
        switch self {
        case .command: return .maskCommand
        case .option: return .maskAlternate
        case .control: return .maskControl
        }
    }
}

/// 받아적기를 켜고 끄는 단축키 설정. 메뉴에서 고르거나 직접 눌러서 지정하고, 다음 실행 때도 유지한다.
/// esc는 이 설정과 따로 받아적는 중에만 끝내는 키로 늘 동작한다.
enum ActivationShortcut: Equatable {
    /// 보조키 하나를 두 번 톡톡 누르기.
    case doubleTap(DoubleTapModifier)
    /// 보조키와 키 하나를 함께 누르기. modifiers는 Carbon 보조키 값(cmdKey 등).
    case keyCombo(keyCode: UInt32, modifiers: UInt32, keyName: String)

    static let userDefaultsKey = "activationShortcut"
    /// 2026-12-02 시몬이 정한 기본값.
    static let standard = ActivationShortcut.doubleTap(.command)

    /// 메뉴에 늘 보이는 선택지.
    static let presets: [ActivationShortcut] = [
        .doubleTap(.command),
        .doubleTap(.option),
        .doubleTap(.control),
        .keyCombo(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(optionKey), keyName: "V"),
        .keyCombo(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(controlKey | optionKey), keyName: "V"),
    ]

    static var saved: ActivationShortcut {
        UserDefaults.standard.string(forKey: userDefaultsKey).flatMap(ActivationShortcut.init(storageValue:)) ?? standard
    }

    func save() {
        UserDefaults.standard.set(storageValue, forKey: Self.userDefaultsKey)
    }

    /// 화면과 메뉴에 보여줄 표기. 예: "⌘ 두 번", "⌃⌥V".
    var label: String {
        switch self {
        case .doubleTap(let modifier):
            return L("%@ 두 번", modifier.symbol)
        case .keyCombo(_, let modifiers, let keyName):
            return Self.modifierSymbols(modifiers) + keyName
        }
    }

    var storageValue: String {
        switch self {
        case .doubleTap(let modifier):
            return "doubleTap:\(modifier.rawValue)"
        case .keyCombo(let keyCode, let modifiers, let keyName):
            return "keyCombo:\(keyCode):\(modifiers):\(keyName)"
        }
    }

    init?(storageValue: String) {
        let parts = storageValue.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
        switch parts.first {
        case "doubleTap":
            guard parts.count == 2, let modifier = DoubleTapModifier(rawValue: parts[1]) else { return nil }
            self = .doubleTap(modifier)
        case "keyCombo":
            guard parts.count == 4, let keyCode = UInt32(parts[1]), let modifiers = UInt32(parts[2]) else { return nil }
            self = .keyCombo(keyCode: keyCode, modifiers: modifiers, keyName: parts[3])
        default:
            return nil
        }
    }

    /// macOS 표기 순서(⌃⌥⇧⌘)로 보조키 기호를 잇는다.
    static func modifierSymbols(_ modifiers: UInt32) -> String {
        var symbols = ""
        if modifiers & UInt32(controlKey) != 0 { symbols += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { symbols += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { symbols += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { symbols += "⌘" }
        return symbols
    }
}

/// 새 단축키를 직접 눌러서 지정하는 작은 창.
/// ⌘, ⌃, ⌥ 가운데 하나 이상과 키 하나를 함께 누르게 한다. F1에서 F20은 혼자 눌러도 된다. esc는 취소.
@MainActor
final class ShortcutRecorderWindow: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private var keyMonitor: Any?
    private let onRecord: (ActivationShortcut) -> Void

    /// F1부터 F20까지 순서대로.
    private static let functionKeyCodes: [Int] = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]

    init(onRecord: @escaping (ActivationShortcut) -> Void) {
        self.onRecord = onRecord
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 130),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.title = L("받아적기 단축키 지정")
        window.isReleasedWhenClosed = false
        window.delegate = self

        let content = NSView(frame: window.contentRect(forFrameRect: window.frame))
        messageLabel.frame = content.bounds.insetBy(dx: 24, dy: 20)
        messageLabel.alignment = .center
        messageLabel.font = .systemFont(ofSize: 14)
        content.addSubview(messageLabel)
        window.contentView = content
    }

    func show() {
        showMessage(L("새 단축키를 누르세요.\n⌘, ⌃, ⌥ 가운데 하나 이상과 키 하나를 함께 누릅니다. esc를 누르면 취소합니다."))
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handle(event)
            return nil
        }
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    private func handle(_ event: NSEvent) {
        if event.keyCode == UInt16(kVK_Escape) {
            window.close()
            return
        }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let hasMainModifier = !flags.intersection([.command, .control, .option]).isEmpty
        guard hasMainModifier || Self.functionKeyCodes.contains(Int(event.keyCode)) else {
            showMessage(L("⌘, ⌃, ⌥ 가운데 하나 이상을 함께 눌러 주세요.\nesc를 누르면 취소합니다."))
            return
        }
        var modifiers: UInt32 = 0
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        let shortcut = ActivationShortcut.keyCombo(
            keyCode: UInt32(event.keyCode), modifiers: modifiers, keyName: Self.keyName(for: event))
        onRecord(shortcut)
        window.close()
    }

    private func showMessage(_ text: String) {
        messageLabel.stringValue = text
    }

    private static func keyName(for event: NSEvent) -> String {
        switch Int(event.keyCode) {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        default:
            if let index = functionKeyCodes.firstIndex(of: Int(event.keyCode)) {
                return "F\(index + 1)"
            }
            // ⌥과 함께 누르면 특수 문자가 나오므로 보조키를 뺀 글자를 쓴다.
            return (event.charactersIgnoringModifiers ?? "?").uppercased()
        }
    }
}
