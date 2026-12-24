// Draws the app icon: a microphone whose sound becomes a pointer. Usage: swift Scripts/make-icon.swift out.iconset
import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func draw(_ pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                                  hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let context = NSGraphicsContext.current!.cgContext
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)

    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: NSColor(red: 0.20, green: 0.24, blue: 0.62, alpha: 1), ending: NSColor(red: 0.10, green: 0.11, blue: 0.32, alpha: 1))!.draw(in: tile, angle: -90)

    let cream = NSColor(red: 0.98, green: 0.96, blue: 0.90, alpha: 1), amber = NSColor(red: 1.0, green: 0.72, blue: 0.24, alpha: 1)
    cream.setFill()
    cream.setStroke()
    NSBezierPath(roundedRect: NSRect(x: 330, y: 470, width: 170, height: 320), xRadius: 85, yRadius: 85).fill()
    let cradle = NSBezierPath()
    cradle.lineWidth = 44
    cradle.lineCapStyle = .round
    cradle.move(to: NSPoint(x: 260, y: 580))
    cradle.line(to: NSPoint(x: 260, y: 545))
    cradle.appendArc(withCenter: NSPoint(x: 415, y: 545), radius: 155, startAngle: 180, endAngle: 360)
    cradle.line(to: NSPoint(x: 570, y: 580))
    cradle.move(to: NSPoint(x: 415, y: 390))
    cradle.line(to: NSPoint(x: 415, y: 270))
    cradle.move(to: NSPoint(x: 320, y: 262))
    cradle.line(to: NSPoint(x: 510, y: 262))
    cradle.stroke()

    // The pointer.
    let pointer = NSBezierPath()
    let points = [(560, 560), (560, 250), (632, 318), (684, 206), (744, 234), (692, 344), (790, 352)]
    pointer.move(to: NSPoint(x: points[0].0, y: points[0].1))
    points.dropFirst().forEach { pointer.line(to: NSPoint(x: $0.0, y: $0.1)) }
    pointer.close()
    pointer.lineJoinStyle = .round
    pointer.lineWidth = 56
    NSColor(red: 0.13, green: 0.15, blue: 0.42, alpha: 1).setStroke()
    pointer.stroke()
    amber.setFill()
    amber.setStroke()
    pointer.lineWidth = 16
    pointer.fill()
    pointer.stroke()

    // Sound.
    for (radius, width) in [(120.0, 34.0), (200.0, 34.0)] {
        let wave = NSBezierPath()
        wave.lineWidth = width
        wave.lineCapStyle = .round
        wave.appendArc(withCenter: NSPoint(x: 540, y: 660), radius: radius, startAngle: -28, endAngle: 48)
        amber.setStroke()
        wave.stroke()
    }
    return bitmap.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: folder.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: folder.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
