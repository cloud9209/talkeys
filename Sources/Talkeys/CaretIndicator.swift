import AppKit

/// 받아적는 동안 글자가 들어가는 자리 옆에 띄우는 작은 소리 크기 표시.
/// 캐럿 위치를 알면 캐럿 바로 아래에, 입력창 테두리만 알면 입력창 오른쪽 위 모서리에 붙인다.
/// 포커스를 가져가지 않고 마우스도 통과시켜서 입력에 방해가 되지 않는다.
@MainActor
final class CaretIndicator {
    private let panel: NSPanel
    private let imageView = NSImageView()
    private let size = NSSize(width: 30, height: 16)
    /// 캐럿과 표시 사이 간격.
    private let caretGap: CGFloat = 3
    /// 입력창 오른쪽 끝에서 안쪽으로 들인 거리.
    private let fieldInset: CGFloat = 10

    init() {
        panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let background = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        background.material = .popover
        background.state = .active
        background.blendingMode = .behindWindow
        background.wantsLayer = true
        background.layer?.cornerRadius = size.height / 2
        background.layer?.masksToBounds = true
        panel.contentView = background

        imageView.frame = background.bounds.insetBy(dx: 4, dy: 1)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        background.addSubview(imageView)
    }

    func setLevel(_ level: Float, time: Double, style: IndicatorStyle) {
        imageView.image = MenuBarIcon.listening(level: level, time: time, style: style, placement: .caret)
    }

    /// 캐럿 바로 아래에 둔다. 아래 공간이 없으면 위에 둔다.
    func show(belowCaret caret: NSRect) {
        var origin = NSPoint(x: caret.minX - 2, y: caret.minY - size.height - caretGap)
        let screenFrame = screen(containing: caret.origin).visibleFrame
        if origin.y < screenFrame.minY {
            origin.y = caret.maxY + caretGap
        }
        place(at: origin, within: screenFrame)
    }

    /// 입력창 오른쪽 위 모서리에 걸쳐 둔다.
    func show(atCornerOf field: NSRect) {
        let origin = NSPoint(x: field.maxX - size.width - fieldInset, y: field.maxY - size.height / 2)
        place(at: origin, within: screen(containing: NSPoint(x: field.midX, y: field.midY)).visibleFrame)
    }

    func hide() {
        panel.orderOut(nil)
    }

    private func place(at origin: NSPoint, within screenFrame: NSRect) {
        let clamped = NSPoint(
            x: min(max(origin.x, screenFrame.minX), screenFrame.maxX - size.width),
            y: min(max(origin.y, screenFrame.minY), screenFrame.maxY - size.height))
        panel.setFrameOrigin(clamped)
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func screen(containing point: NSPoint) -> NSScreen {
        NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main ?? NSScreen.screens[0]
    }
}
