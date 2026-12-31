import AppKit
import ApplicationServices

/// 지금 키보드 입력을 받는 곳의 텍스트 캐럿 위치를 손쉬운 사용 API로 찾는다. 손쉬운 사용 권한이 필요하다.
/// 앱마다 지원 정도가 달라서 못 찾을 수 있다. 그때는 이유를 돌려준다.
enum TextCaretLocator {
    enum Result {
        /// 캐럿 사각형(AppKit 화면 좌표, 왼쪽 아래 원점). 폭은 0일 수 있다.
        case caret(NSRect)
        /// 캐럿 위치는 못 받았고 입력창 테두리만 받았다(Chromium 입력창 등).
        case field(NSRect)
        /// 포커스가 버튼, 라디오 버튼처럼 글자를 넣을 수 없는 요소에 있다.
        case notTextInput(role: String)
        case unavailable(String)

        var kind: String {
            switch self {
            case .caret: return "캐럿"
            case .field: return "입력창"
            case .notTextInput(let role): return "입력칸 아님(\(role))"
            case .unavailable(let reason): return "없음(\(reason))"
            }
        }
    }

    /// 포커스된 요소가 글자를 넣는 곳인지.
    enum FocusKind: Equatable {
        /// 입력창, 여러 줄 입력칸, 검색창, 웹의 편집 가능한 영역.
        case textInput
        /// 버튼, 라디오 버튼, 체크박스, 링크처럼 글자를 넣는 곳이 아닌 것이 확실한 요소.
        case notTextInput(role: String)
        /// 판단할 정보가 없다. 글자 입력은 막지 않는다(앱마다 정보를 주는 정도가 달라서).
        case unknown(role: String)
    }

    /// 글자를 넣는 요소의 역할.
    private static let textInputRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
    /// 글자를 넣는 곳이 아닌 것이 확실한 요소의 역할. 이곳에 포커스가 있으면 표시를 숨기고 글자도 넣지 않는다.
    private static let nonTextRoles: Set<String> = [
        "AXButton", "AXRadioButton", "AXCheckBox", "AXLink", "AXPopUpButton", "AXMenuButton",
        "AXMenu", "AXMenuItem", "AXMenuBarItem", "AXDisclosureTriangle", "AXSlider", "AXIncrementor",
        "AXColorWell", "AXImage", "AXStaticText", "AXToolbar", "AXTabGroup", "AXRadioGroup",
        "AXList", "AXOutline", "AXTable", "AXRow", "AXCell", "AXColumn", "AXSplitter", "AXScrollBar",
    ]

    /// 지금 앞에 있는 앱에서 포커스된 요소가 글자를 넣는 곳인지 본다.
    static func focusKind(in app: NSRunningApplication?) -> FocusKind {
        guard let element = focusedElement(in: app) else { return .unknown(role: "포커스된 요소 없음") }
        return classify(element)
    }

    static func classify(_ element: AXUIElement) -> FocusKind {
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        let role = copyAttribute(element, kAXRoleAttribute) as? String ?? "역할 없음"
        let subrole = copyAttribute(element, kAXSubroleAttribute) as? String
        if textInputRoles.contains(role) || subrole == "AXSearchField" { return .textInput }
        if nonTextRoles.contains(role) { return .notTextInput(role: role) }
        // 웹의 편집 가능한 영역(contenteditable)은 역할이 AXGroup, AXWebArea 등이라 다른 단서로 본다.
        if copyAttribute(element, "AXEditableAncestor") != nil || isSettable(element, kAXSelectedTextRangeAttribute) {
            return .textInput
        }
        return .unknown(role: role)
    }

    /// 응답이 늦은 앱 때문에 메인 스레드가 멈추지 않도록 짧게 기다린다.
    private static let messagingTimeout: Float = 0.1
    /// 이보다 높은 사각형은 캐럿이 아니라 입력창 전체로 본다.
    private static let maxCaretHeight: CGFloat = 80

    /// app은 지금 앞에 있는 앱. 앱에게 먼저 묻고, 대답이 없으면 시스템 전체에 묻는다.
    /// 표시는 글자를 넣는 요소에만 붙인다. 판단할 정보가 없는 요소는 캐럿 위치를 줄 때만 붙인다.
    static func locate(in app: NSRunningApplication?) -> Result {
        guard let element = focusedElement(in: app) else { return .unavailable("포커스된 요소 없음") }
        let kind = classify(element)
        if case .notTextInput(let role) = kind { return .notTextInput(role: role) }

        let fieldFrame = frame(of: element)
        if let caret = caretRect(in: element, within: fieldFrame) {
            return .caret(appKitRect(fromAccessibility: caret))
        }
        if kind == .textInput, let fieldFrame {
            return .field(appKitRect(fromAccessibility: fieldFrame))
        }
        if case .unknown(let role) = kind { return .unavailable("입력칸인지 알 수 없음, \(role)") }
        return .unavailable("캐럿과 입력창 위치를 주지 않음")
    }

    private static func focusedElement(in app: NSRunningApplication?) -> AXUIElement? {
        var candidates: [AXUIElement] = []
        if let app { candidates.append(AXUIElementCreateApplication(app.processIdentifier)) }
        candidates.append(AXUIElementCreateSystemWide())
        var focusedElement: AXUIElement?
        for candidate in candidates {
            AXUIElementSetMessagingTimeout(candidate, messagingTimeout)
            if let value = copyAttribute(candidate, kAXFocusedUIElementAttribute),
               CFGetTypeID(value) == AXUIElementGetTypeID() {
                focusedElement = (value as! AXUIElement)
                break
            }
        }
        if let focusedElement { AXUIElementSetMessagingTimeout(focusedElement, messagingTimeout) }
        return focusedElement
    }

    private static func isSettable(_ element: AXUIElement, _ attribute: String) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, attribute as CFString, &settable) == .success && settable.boolValue
    }

    /// 텍스트 선택 범위로 캐럿 사각형을 구한다. 입력창 밖으로 나가는 값은 버린다.
    private static func caretRect(in element: AXUIElement, within fieldFrame: CGRect?) -> CGRect? {
        guard let rangeValue = copyAttribute(element, kAXSelectedTextRangeAttribute),
              CFGetTypeID(rangeValue) == AXValueGetTypeID() else { return nil }
        var selection = CFRange()
        guard AXValueGetValue(rangeValue as! AXValue, .cfRange, &selection) else { return nil }

        var candidates: [CGRect] = []
        // 1) 캐럿 위치 그대로(길이 0)
        if let rect = bounds(of: element, range: CFRange(location: selection.location, length: 0)) {
            candidates.append(rect)
        }
        // 2) 바로 앞 글자의 오른쪽 끝
        if selection.location > 0,
           let rect = bounds(of: element, range: CFRange(location: selection.location - 1, length: 1)) {
            candidates.append(CGRect(x: rect.maxX, y: rect.minY, width: 0, height: rect.height))
        }
        // 3) 바로 뒤 글자의 왼쪽 끝
        if let rect = bounds(of: element, range: CFRange(location: selection.location, length: 1)) {
            candidates.append(CGRect(x: rect.minX, y: rect.minY, width: 0, height: rect.height))
        }
        return candidates.first { rect in
            guard let fieldFrame else { return true }
            return fieldFrame.insetBy(dx: -4, dy: -4).contains(CGPoint(x: rect.minX, y: rect.midY))
        }
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        guard let positionValue = copyAttribute(element, kAXPositionAttribute),
              let sizeValue = copyAttribute(element, kAXSizeAttribute),
              CFGetTypeID(positionValue) == AXValueGetTypeID(),
              CFGetTypeID(sizeValue) == AXValueGetTypeID() else { return nil }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &position),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: position, size: size)
    }

    private static func copyAttribute(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    /// 손쉬운 사용 좌표(주 화면 왼쪽 위 원점)의 글자 범위 사각형. 쓸 수 없는 값이면 nil.
    private static func bounds(of element: AXUIElement, range: CFRange) -> CGRect? {
        var mutableRange = range
        guard let rangeValue = AXValueCreate(.cfRange, &mutableRange) else { return nil }
        var boundsValue: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
                element, kAXBoundsForRangeParameterizedAttribute as CFString, rangeValue, &boundsValue) == .success,
              let boundsValue, CFGetTypeID(boundsValue) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(boundsValue as! AXValue, .cgRect, &rect) else { return nil }
        guard rect.height > 0, rect.height <= maxCaretHeight, rect.minX > 0 else { return nil }
        return rect
    }

    private static func appKitRect(fromAccessibility rect: CGRect) -> NSRect {
        let primaryScreenHeight = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: rect.minX, y: primaryScreenHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// Electron 앱(Paseo, Slack, Discord 등)은 요청해야 텍스트 정보를 연다. 받아적는 동안만 켜고 끝나면 되돌린다.
/// VS Code는 이 값이 켜지면 화면 낭독기 모드로 바뀌므로 건드리지 않는다.
final class ElectronAccessibilitySession {
    private static let attribute = "AXManualAccessibility" as CFString
    private static let excludedBundleIdentifiers: Set<String> = ["com.microsoft.VSCode"]
    private var enabledProcessIdentifier: pid_t?

    func begin(for app: NSRunningApplication?) {
        end()
        guard let app, !Self.excludedBundleIdentifiers.contains(app.bundleIdentifier ?? "") else { return }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.1)
        var current: CFTypeRef?
        // Electron 앱이 아니면 이 속성을 지원하지 않는다. 이미 켜져 있으면 그대로 둔다.
        guard AXUIElementCopyAttributeValue(appElement, Self.attribute, &current) == .success,
              (current as? Bool) == false else { return }
        if AXUIElementSetAttributeValue(appElement, Self.attribute, kCFBooleanTrue) == .success {
            enabledProcessIdentifier = app.processIdentifier
        }
    }

    func end() {
        guard let processIdentifier = enabledProcessIdentifier else { return }
        let appElement = AXUIElementCreateApplication(processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.1)
        _ = AXUIElementSetAttributeValue(appElement, Self.attribute, kCFBooleanFalse)
        enabledProcessIdentifier = nil
    }
}
