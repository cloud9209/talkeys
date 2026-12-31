import AppKit

/// 받아적기가 실패했을 때 이유를 화면 아래 가운데에 잠깐 띄우는 작은 표시.
/// 포커스를 가져가지 않아서, 글자를 입력받는 앱은 그대로 앞에 남는다.
@MainActor
final class DictationIndicator {
    private let panel: NSPanel
    private let dotView = NSView()
    private let label = NSTextField(labelWithString: "")
    private var hideTask: Task<Void, Never>?

    private let height: CGFloat = 40
    private let horizontalPadding: CGFloat = 16
    private let dotSize: CGFloat = 10
    private let dotToLabelSpacing: CGFloat = 10
    private let bottomMargin: CGFloat = 96

    init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: height),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let background = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 200, height: height))
        background.material = .hudWindow
        background.state = .active
        background.blendingMode = .behindWindow
        background.wantsLayer = true
        background.layer?.cornerRadius = height / 2
        background.layer?.masksToBounds = true
        background.autoresizingMask = [.width, .height]
        panel.contentView = background

        dotView.wantsLayer = true
        dotView.layer?.cornerRadius = dotSize / 2
        background.addSubview(dotView)

        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .labelColor
        background.addSubview(label)
    }

    /// 실패했을 때만 이유를 잠깐 띄운다. 그 밖의 상태에서는 화면을 가리지 않도록 숨긴다.
    func render(_ state: DictationState) {
        hideTask?.cancel()
        guard case .failed(let message) = state else {
            panel.orderOut(nil)
            return
        }
        show(text: message, dotColor: .systemOrange, isPulsing: false)
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { self?.panel.orderOut(nil) }
        }
    }

    private func show(text: String, dotColor: NSColor, isPulsing: Bool) {
        label.stringValue = text
        label.sizeToFit()
        dotView.layer?.backgroundColor = dotColor.cgColor

        let width = horizontalPadding + dotSize + dotToLabelSpacing + label.frame.width + horizontalPadding
        dotView.frame = NSRect(x: horizontalPadding, y: (height - dotSize) / 2, width: dotSize, height: dotSize)
        label.frame.origin = NSPoint(
            x: horizontalPadding + dotSize + dotToLabelSpacing, y: (height - label.frame.height) / 2)

        dotView.layer?.removeAnimation(forKey: "pulse")
        if isPulsing {
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1.0
            pulse.toValue = 0.3
            pulse.duration = 0.7
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            dotView.layer?.add(pulse, forKey: "pulse")
        }

        // 지금 키보드 입력을 받는 화면의 아래 가운데에 둔다.
        let screenFrame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
        let origin = NSPoint(x: screenFrame.midX - width / 2, y: screenFrame.minY + bottomMargin)
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: true)
        panel.orderFrontRegardless()
    }
}
