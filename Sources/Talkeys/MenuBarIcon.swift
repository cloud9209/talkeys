import AppKit

/// 받아적는 중 표시의 색. 메뉴에서 고르고 다음 실행 때도 유지한다.
enum IndicatorStyle: String, CaseIterable {
    /// 메뉴 막대에서는 다른 아이콘처럼 흑백, 캐럿 옆에서는 회색. 가장 조용하다.
    case monochrome
    /// macOS 설정의 강조색을 따른다.
    case accent
    /// 파랑에서 분홍, 주황으로 천천히 흐르는 색.
    case gradient

    static let userDefaultsKey = "indicatorStyle"

    static var saved: IndicatorStyle {
        UserDefaults.standard.string(forKey: userDefaultsKey).flatMap(IndicatorStyle.init(rawValue:)) ?? .monochrome
    }

    var menuTitle: String {
        switch self {
        case .monochrome: return L("단색")
        case .accent: return L("시스템 강조색")
        case .gradient: return L("그라데이션")
        }
    }
}

/// 받아적는 중 표시를 어디에 그리는지.
enum IndicatorPlacement {
    case menuBar
    case caret
}

/// 메뉴 막대 아이콘과 캐럿 옆 표시의 그림. 대기 중에는 Talkeys 로고, 받아적는 중에는 말소리 크기에 맞춰 움직이는 막대.
enum MenuBarIcon {
    /// Talkeys 로고 (비스듬한 음성 파형 네 줄, docs/brand/talkeys-logo.svg). 16×16 격자의 시작점과 끝점.
    private static let logoStrokes: [(CGPoint, CGPoint)] = [
        (CGPoint(x: 2.5, y: 6.5), CGPoint(x: 6.5, y: 2.5)),
        (CGPoint(x: 3, y: 11), CGPoint(x: 11, y: 3)),
        (CGPoint(x: 8.5, y: 10.5), CGPoint(x: 10.5, y: 8.5)),
        (CGPoint(x: 10, y: 14), CGPoint(x: 14, y: 10)),
    ]

    /// 메뉴 막대용 로고. 시스템이 메뉴 막대 색에 맞춰 칠하는 템플릿 이미지다. 준비 중에는 흐리게 그린다.
    static func logo(dimmed: Bool = false) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { rect in
            let unit = rect.width / 16
            NSColor.black.withAlphaComponent(dimmed ? 0.45 : 1).setStroke()
            for (start, end) in logoStrokes {
                let path = NSBezierPath()
                path.move(to: CGPoint(x: start.x * unit, y: start.y * unit))
                path.line(to: CGPoint(x: end.x * unit, y: end.y * unit))
                path.lineWidth = 1.5 * unit
                path.lineCapStyle = .round
                path.stroke()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Talkeys"
        return image
    }

    static func symbol(_ name: String) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "Talkeys")
        image?.isTemplate = true
        return image
    }

    /// level은 0에서 1 사이의 말소리 크기, time은 막대가 살짝 출렁이고 색이 흐르게 하는 시각(초).
    /// 조용할 때도 짧은 막대가 남아서 받아적는 중이라는 것은 알 수 있다.
    static func listening(level: Float, time: Double, style: IndicatorStyle, placement: IndicatorPlacement) -> NSImage {
        let size = NSSize(width: 20, height: 18)
        let barWidth: CGFloat = 2.2
        let gap: CGFloat = 1.8
        let minHeight: CGFloat = 2.6
        let maxHeight: CGFloat = 15
        // 가운데 막대가 가장 크게 움직인다.
        let weights: [CGFloat] = [0.5, 0.8, 1.0, 0.8, 0.5]
        let clampedLevel = CGFloat(max(0, min(1, level)))
        // 메뉴 막대의 단색은 시스템이 메뉴 막대 색에 맞춰 칠하도록 템플릿 이미지로 만든다.
        let isTemplate = style == .monochrome && placement == .menuBar

        let image = NSImage(size: size, flipped: false) { rect in
            let totalWidth = CGFloat(weights.count) * barWidth + CGFloat(weights.count - 1) * gap
            var x = (rect.width - totalWidth) / 2
            for (index, weight) in weights.enumerated() {
                let wobble = CGFloat(0.75 + 0.25 * sin(time * 9 + Double(index) * 1.7))
                let height = minHeight + (maxHeight - minHeight) * clampedLevel * weight * wobble
                let bar = NSRect(x: x, y: (rect.height - height) / 2, width: barWidth, height: height)
                color(for: style, isTemplate: isTemplate, barIndex: index, barCount: weights.count, time: time).setFill()
                NSBezierPath(roundedRect: bar, xRadius: barWidth / 2, yRadius: barWidth / 2).fill()
                x += barWidth + gap
            }
            return true
        }
        image.isTemplate = isTemplate
        image.accessibilityDescription = L("Talkeys 받아적는 중")
        return image
    }

    private static func color(for style: IndicatorStyle, isTemplate: Bool, barIndex: Int, barCount: Int, time: Double) -> NSColor {
        switch style {
        case .monochrome:
            return isTemplate ? .black : .secondaryLabelColor
        case .accent:
            return .controlAccentColor
        case .gradient:
            // 막대마다 조금씩 다른 자리에서 시작해 시간이 지나며 색이 옆으로 흐른다.
            let position = (Double(barIndex) / Double(barCount) * 0.6 + time * 0.12).truncatingRemainder(dividingBy: 1)
            return gradientColor(at: position)
        }
    }

    /// 0에서 1 사이 위치의 그라데이션 색. 끝에서 처음으로 자연스럽게 이어진다.
    private static let gradientStops: [NSColor] = [
        NSColor(srgbRed: 0.30, green: 0.62, blue: 1.00, alpha: 1),   // 파랑
        NSColor(srgbRed: 0.55, green: 0.42, blue: 1.00, alpha: 1),   // 보라
        NSColor(srgbRed: 0.93, green: 0.40, blue: 0.80, alpha: 1),   // 분홍
        NSColor(srgbRed: 1.00, green: 0.60, blue: 0.35, alpha: 1),   // 주황
    ]

    private static func gradientColor(at position: Double) -> NSColor {
        let scaled = position * Double(gradientStops.count)
        let index = Int(scaled) % gradientStops.count
        let next = (index + 1) % gradientStops.count
        let fraction = CGFloat(scaled - Double(Int(scaled)))
        return gradientStops[index].blended(withFraction: fraction, of: gradientStops[next]) ?? gradientStops[index]
    }
}
