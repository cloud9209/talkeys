import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// 이미 입력한 글자를 목표 문장으로 바꾸려면 뒤에서 몇 글자를 지우고 무엇을 덧붙여야 하는지.
struct TextEdit: Equatable {
    let deleteCount: Int
    let insert: String
}

/// 앞에서부터 같은 부분은 그대로 두고, 달라지는 지점부터 지우고 다시 쓴다.
func textEdit(from typedText: String, to targetText: String) -> TextEdit {
    let commonPrefixLength = zip(typedText, targetText).prefix { $0 == $1 }.count
    return TextEdit(
        deleteCount: typedText.count - commonPrefixLength,
        insert: String(targetText.dropFirst(commonPrefixLength)))
}

/// 엔진이 주는 전체 문장을 입력창에 어떻게 반영할지 정한다. 키를 직접 누르지 않아서 따로 시험할 수 있다.
struct InsertionPlanner {
    /// 이번 받아적기 세션에서 지금까지 입력창에 넣은 문장. Return 뒤에는 그 뒤로 넣은 것만 담는다.
    private(set) var typedText = ""
    /// 엔진이 주는 전체 문장 가운데 이미 Return으로 보낸 앞부분의 글자 수.
    private var submittedLength = 0
    /// Return 직후에는 확정되며 붙은 마침표, 물음표, 공백을 새 입력창 맨 앞에 넣지 않는다.
    private var isRightAfterSubmit = false

    /// 사용자가 Return을 눌렀다. 그때까지 넣은 글자는 보냈거나 줄을 바꾼 것으로 보고 더는 고치지 않는다.
    mutating func markSubmitted() {
        submittedLength += typedText.count
        typedText = ""
        isRightAfterSubmit = true
    }

    /// 입력창의 글자가 목표 문장과 같아지려면 몇 글자를 지우고 무엇을 넣어야 하는지.
    mutating func plan(for targetText: String) -> TextEdit {
        // 한글이 자모로 풀려 오면 지우는 글자 수가 어긋나므로 완성형으로 맞춘다.
        var visibleTarget = String(targetText.precomposedStringWithCanonicalMapping.dropFirst(submittedLength))
        if isRightAfterSubmit {
            let leading = visibleTarget.prefix { $0.isPunctuation || $0.isWhitespace }
            submittedLength += leading.count
            visibleTarget.removeFirst(leading.count)
            if !visibleTarget.isEmpty { isRightAfterSubmit = false }
        }
        let edit = textEdit(from: typedText, to: visibleTarget)
        typedText = visibleTarget
        return edit
    }
}

/// 지금 포커스된 입력창에 키보드 이벤트로 글자를 넣는다. 손쉬운 사용 권한이 필요하다.
final class FocusedTextInserter {
    private var planner = InsertionPlanner()
    var typedText: String { planner.typedText }

    private let eventSource = CGEventSource(stateID: .privateState)
    private let deleteKeyCode: CGKeyCode = 51
    /// 한 이벤트에 긴 문자열을 실으면 일부 앱이 잘라서, 짧게 나눠 보낸다.
    private let maxUTF16UnitsPerEvent = 20

    /// 손쉬운 사용 권한이 있는지 확인한다. 없으면 시스템 안내 창을 띄운다.
    static func hasAccessibilityPermission(promptIfMissing: Bool) -> Bool {
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([promptKey: promptIfMissing] as CFDictionary)
    }

    func beginSession() {
        planner = InsertionPlanner()
    }

    func markSubmitted() {
        planner.markSubmitted()
    }

    /// 입력창의 글자가 목표 문장과 같아지도록 필요한 만큼만 지우고 덧붙인다.
    /// 포커스가 버튼처럼 글자를 넣는 곳이 아닌 요소에 있으면 넣지 않고 기다린다.
    /// 그 앱의 단축키가 받아적은 글자로 실행되지 않게 하려는 것이다. 입력칸으로 돌아오면 밀린 글자를 이어서 넣는다.
    /// 돌려주는 값은 넣지 못하고 미룬 경우의 요소 역할.
    @discardableResult
    func update(to targetText: String) -> String? {
        if case .notTextInput(let role) = TextCaretLocator.focusKind(in: NSWorkspace.shared.frontmostApplication) {
            return role
        }
        let edit = planner.plan(for: targetText)
        for _ in 0..<edit.deleteCount {
            postKeyPress(deleteKeyCode)
        }
        if !edit.insert.isEmpty {
            postText(edit.insert)
        }
        return nil
    }

    private func postKeyPress(_ keyCode: CGKeyCode) {
        for keyDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: eventSource, virtualKey: keyCode, keyDown: keyDown) else { continue }
            // 단축키의 Option이 아직 눌려 있어도 섞이지 않게 보조키를 비운다.
            event.flags = []
            event.post(tap: .cghidEventTap)
        }
    }

    private func postText(_ text: String) {
        let units = Array(text.utf16)
        var start = 0
        while start < units.count {
            var end = min(start + maxUTF16UnitsPerEvent, units.count)
            // 이모지 같은 4바이트 글자가 반으로 잘리지 않게 한다.
            if end < units.count, UTF16.isLeadSurrogate(units[end - 1]) { end -= 1 }
            let chunk = Array(units[start..<end])
            for keyDown in [true, false] {
                guard let event = CGEvent(keyboardEventSource: eventSource, virtualKey: 0, keyDown: keyDown) else { continue }
                event.flags = []
                event.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                event.post(tap: .cghidEventTap)
            }
            start = end
        }
    }
}
