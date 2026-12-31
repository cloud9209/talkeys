import Carbon.HIToolbox
import CoreGraphics
import Foundation

/// 받아적기 모드를 켜고 끄는 키 조합.
struct DictationShortcut {
    let id: UInt32
    let keyCode: UInt32
    let modifiers: UInt32
    /// 화면과 로그에 보여줄 표기.
    let label: String

    /// 키보드 이벤트에서 비교할 보조키 조합.
    var eventFlags: CGEventFlags {
        var flags: CGEventFlags = []
        if modifiers & UInt32(cmdKey) != 0 { flags.insert(.maskCommand) }
        if modifiers & UInt32(controlKey) != 0 { flags.insert(.maskControl) }
        if modifiers & UInt32(optionKey) != 0 { flags.insert(.maskAlternate) }
        if modifiers & UInt32(shiftKey) != 0 { flags.insert(.maskShift) }
        return flags
    }

    /// Option+V (2026-12-01 결정).
    static let optionV = DictationShortcut(id: 1, keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(optionKey), label: "⌥V")
    /// Control+Option+V. Option만 쓴 조합이 막히는 macOS에서도 동작하는 예비 조합.
    static let controlOptionV = DictationShortcut(
        id: 2, keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(controlKey | optionKey), label: "⌃⌥V")
    /// esc. 받아적는 중에만 가로채서 받아적기를 끝낸다.
    static let escape = DictationShortcut(id: 3, keyCode: UInt32(kVK_Escape), modifiers: 0, label: "esc")
}

/// 어느 앱이 앞에 있든 동작하는 단축키. 등록된 조합은 다른 앱으로 전달되지 않는다.
final class GlobalHotKey {
    let shortcut: DictationShortcut
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private let onPress: () -> Void

    /// 등록에 실패하면 nil을 돌려준다.
    init?(shortcut: DictationShortcut, onPress: @escaping () -> Void) {
        self.shortcut = shortcut
        self.onPress = onPress

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                let hotKey = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
                // 단축키가 여러 개 등록돼 있으므로, 눌린 것이 내 조합일 때만 반응한다.
                var pressedID = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &pressedID)
                guard status == noErr, pressedID.id == hotKey.shortcut.id else { return OSStatus(eventNotHandledErr) }
                hotKey.onPress()
                return noErr
            },
            1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &eventHandlerRef)
        guard installStatus == noErr else { return nil }

        // "VTYP"
        let hotKeyID = EventHotKeyID(signature: OSType(0x5654_5950), id: shortcut.id)
        let registerStatus = RegisterEventHotKey(
            shortcut.keyCode, shortcut.modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
        guard registerStatus == noErr else {
            AppLog.write("단축키 \(shortcut.label) 등록 실패 status=\(registerStatus)")
            if let eventHandlerRef { RemoveEventHandler(eventHandlerRef) }
            return nil
        }
    }

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let eventHandlerRef { RemoveEventHandler(eventHandlerRef) }
    }
}

/// 키보드 이벤트를 직접 가로채는 단축키. 손쉬운 사용 권한이 있어야 만들 수 있다.
/// Option만 쓴 조합은 시스템 단축키 등록이 막히는 macOS가 있어서, Option+V는 이 방식으로 잡는다.
/// 가로챈 키는 다른 앱으로 전달하지 않으므로 원래 입력되던 글자(√)는 찍히지 않는다.
/// isActive가 false인 동안에는 가로채지 않고 그대로 앞 앱에 넘긴다.
final class KeyEventTapHotKey {
    let shortcut: DictationShortcut
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private let isActive: () -> Bool
    private let onPress: () -> Void

    /// 권한이 없어서 만들 수 없으면 nil을 돌려준다.
    init?(shortcut: DictationShortcut, isActive: @escaping () -> Bool = { true }, onPress: @escaping () -> Void) {
        self.shortcut = shortcut
        self.isActive = isActive
        self.onPress = onPress

        let eventMask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let eventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: eventMask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let hotKey = Unmanaged<KeyEventTapHotKey>.fromOpaque(userInfo).takeUnretainedValue()
                // 시스템이 가로채기를 꺼 버리면 다시 켠다.
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let eventTap = hotKey.eventTap { CGEvent.tapEnable(tap: eventTap, enable: true) }
                    return Unmanaged.passUnretained(event)
                }
                guard type == .keyDown, hotKey.matches(event), hotKey.isActive() else {
                    return Unmanaged.passUnretained(event)
                }
                // 키를 누르고 있어서 반복되는 이벤트는 삼키기만 한다.
                if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                    hotKey.onPress()
                }
                return nil
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return nil }

        self.eventTap = eventTap
        let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0)
        self.runLoopSource = runLoopSource
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: eventTap, enable: true)
    }

    private func matches(_ event: CGEvent) -> Bool {
        let comparedFlags: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]
        return event.getIntegerValueField(.keyboardEventKeycode) == Int64(shortcut.keyCode)
            && event.flags.intersection(comparedFlags) == shortcut.eventFlags
    }

    deinit {
        if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: false) }
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
    }
}

/// Return(보내기, 줄바꿈)이 눌리는 것을 지켜본다. 키는 가로채지 않고 그대로 앞 앱에 넘긴다.
/// 메시지를 보낸 뒤에 도착한 마침표가 빈 입력창 맨 앞에 적히는 것을 막는 데 쓴다.
final class ReturnKeyObserver {
    private static let returnKeyCodes: Set<Int64> = [Int64(kVK_Return), Int64(kVK_ANSI_KeypadEnter)]
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private let onReturn: () -> Void

    /// 손쉬운 사용 권한이 없어서 만들 수 없으면 nil을 돌려준다.
    init?(onReturn: @escaping () -> Void) {
        self.onReturn = onReturn
        guard let eventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue),
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let observer = Unmanaged<ReturnKeyObserver>.fromOpaque(userInfo).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let eventTap = observer.eventTap { CGEvent.tapEnable(tap: eventTap, enable: true) }
                } else if type == .keyDown,
                          ReturnKeyObserver.returnKeyCodes.contains(event.getIntegerValueField(.keyboardEventKeycode)),
                          event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                    observer.onReturn()
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return nil }
        self.eventTap = eventTap
        let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0)
        self.runLoopSource = runLoopSource
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: eventTap, enable: true)
    }

    deinit {
        if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: false) }
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
    }
}

/// 보조키(⌘, ⌥, ⌃ 중 하나) 하나만 두 번 톡톡 눌렀는지 판단한다. 키를 직접 다루지 않아서 따로 시험할 수 있다.
/// ⌘C처럼 다른 키와 함께 누른 경우, 오래 누른 경우, 두 번 사이가 먼 경우는 세지 않는다.
struct ModifierDoubleTapRecognizer {
    enum Input {
        /// 보조키 상태가 바뀌었다. targetOnly는 지켜보는 보조키 하나만 눌린 상태, noModifiers는 아무 보조키도 없는 상태.
        case targetOnly
        case noModifiers
        case otherModifiers
        /// 보조키가 아닌 키를 누르거나 마우스를 눌렀다.
        case otherInput
    }

    /// 한 번 누르고 떼는 데 이보다 오래 걸리면 톡 누른 것으로 보지 않는다.
    static let maxPressSeconds = 0.3
    /// 첫 번째를 뗀 뒤 두 번째를 이 안에 눌러야 한다.
    static let maxGapSeconds = 0.4

    private var targetDownTime: Double?
    private var isCurrentPressDirty = false
    private var tapCount = 0
    private var lastTapEndTime = -Double.infinity

    /// 두 번째 톡이 끝난 순간 true를 돌려준다.
    mutating func handle(_ input: Input, at time: Double) -> Bool {
        switch input {
        case .targetOnly:
            if targetDownTime == nil {
                if time - lastTapEndTime > Self.maxGapSeconds { tapCount = 0 }
                targetDownTime = time
                isCurrentPressDirty = false
            }
        case .noModifiers:
            guard let downTime = targetDownTime else { return false }
            targetDownTime = nil
            guard !isCurrentPressDirty, time - downTime <= Self.maxPressSeconds else {
                tapCount = 0
                return false
            }
            tapCount += 1
            lastTapEndTime = time
            if tapCount == 2 {
                tapCount = 0
                return true
            }
        case .otherModifiers:
            targetDownTime = nil
            tapCount = 0
        case .otherInput:
            isCurrentPressDirty = true
            tapCount = 0
        }
        return false
    }
}

/// 보조키 두 번 누르기를 지켜본다. 보조키는 가로채지 않고 그대로 앞 앱에 넘긴다. 손쉬운 사용 권한이 필요하다.
final class ModifierDoubleTapDetector {
    private var recognizer = ModifierDoubleTapRecognizer()
    /// 지켜보는 보조키(.maskCommand, .maskAlternate, .maskControl 중 하나).
    private let target: CGEventFlags
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private let onDoubleTap: () -> Void

    init?(target: CGEventFlags, onDoubleTap: @escaping () -> Void) {
        self.target = target
        self.onDoubleTap = onDoubleTap
        let watchedTypes: [CGEventType] = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let eventMask = watchedTypes.reduce(CGEventMask(0)) { $0 | CGEventMask(1 << $1.rawValue) }
        guard let eventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: eventMask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let detector = Unmanaged<ModifierDoubleTapDetector>.fromOpaque(userInfo).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let eventTap = detector.eventTap { CGEvent.tapEnable(tap: eventTap, enable: true) }
                    return Unmanaged.passUnretained(event)
                }
                let input: ModifierDoubleTapRecognizer.Input
                if type == .flagsChanged {
                    let modifiers = event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskSecondaryFn])
                    if modifiers == detector.target {
                        input = .targetOnly
                    } else if modifiers.isEmpty {
                        input = .noModifiers
                    } else {
                        input = .otherModifiers
                    }
                } else {
                    input = .otherInput
                }
                let seconds = Double(event.timestamp) / 1_000_000_000
                if detector.recognizer.handle(input, at: seconds) {
                    detector.onDoubleTap()
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return nil }
        self.eventTap = eventTap
        let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0)
        self.runLoopSource = runLoopSource
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: eventTap, enable: true)
    }

    deinit {
        if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: false) }
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
    }
}
