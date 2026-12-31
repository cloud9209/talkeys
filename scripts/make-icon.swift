// 로고(docs/brand/talkeys-logo.svg와 같은 네 줄)로 앱 아이콘 Resources/AppIcon.icns를 만든다.
// 사용: swift scripts/make-icon.swift
import AppKit

/// 16×16 격자에서 로고의 네 줄 (시작점, 끝점). 굵기 1.5, 끝이 둥글다.
let strokes: [(CGPoint, CGPoint)] = [
    (CGPoint(x: 2.5, y: 6.5), CGPoint(x: 6.5, y: 2.5)),
    (CGPoint(x: 3, y: 11), CGPoint(x: 11, y: 3)),
    (CGPoint(x: 8.5, y: 10.5), CGPoint(x: 10.5, y: 8.5)),
    (CGPoint(x: 10, y: 14), CGPoint(x: 14, y: 10)),
]
let ink = NSColor(srgbRed: 0x27 / 255.0, green: 0x2B / 255.0, blue: 0x33 / 255.0, alpha: 1)

func render(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(pixels) / 1024
    // macOS 아이콘 격자: 1024 캔버스 안 824 크기의 둥근 사각형.
    let tile = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185 * s, yRadius: 185 * s)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
    shadow.shadowBlurRadius = 20 * s
    shadow.shadowOffset = NSSize(width: 0, height: -8 * s)
    shadow.set()
    NSColor.white.setFill()
    tilePath.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: .white, ending: NSColor(srgbRed: 0.925, green: 0.918, blue: 0.902, alpha: 1))!
        .draw(in: tilePath, angle: -90)
    // 로고 16 단위를 타일 가운데 560px에 놓는다. SVG는 y가 아래로 커지므로 뒤집는다.
    let unit = 560 * s / 16
    let origin = CGPoint(x: 512 * s - 8 * unit, y: 512 * s + 8 * unit)
    ink.setStroke()
    for (a, b) in strokes {
        let path = NSBezierPath()
        path.move(to: CGPoint(x: origin.x + a.x * unit, y: origin.y - a.y * unit))
        path.line(to: CGPoint(x: origin.x + b.x * unit, y: origin.y - b.y * unit))
        path.lineWidth = 1.5 * unit
        path.lineCapStyle = .round
        path.stroke()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try render(size).write(to: iconset.appendingPathComponent("icon_\(size)x\(size).png"))
    try render(size * 2).write(to: iconset.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try process.run()
process.waitUntilExit()
try render(1024).write(to: URL(fileURLWithPath: "docs/brand/talkeys-app-icon.png"))
print(process.terminationStatus == 0 ? "wrote Resources/AppIcon.icns" : "iconutil failed")
