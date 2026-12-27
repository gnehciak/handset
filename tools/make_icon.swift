import AppKit
// Draws the app icon: a phone with a pointer on it.
let s: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
func c(_ h: Int) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
NSGradient(starting: c(0x2FA77F), ending: c(0x147257))!.draw(in: tile, angle: -90)
let phone = NSBezierPath(roundedRect: NSRect(x: 322, y: 206, width: 380, height: 612), xRadius: 72, yRadius: 72)
c(0x10261F).setFill(); phone.fill()
let screen = NSBezierPath(roundedRect: NSRect(x: 348, y: 232, width: 328, height: 560), xRadius: 48, yRadius: 48)
c(0xF4F7F2).setFill(); screen.fill()
// Pointer, in a y-down 0…1 box.
let pts: [(CGFloat, CGFloat)] = [(0, 0), (0, 0.86), (0.2, 0.67), (0.33, 0.98), (0.47, 0.92), (0.34, 0.62), (0.61, 0.62)]
let arrow = NSBezierPath()
for (i, p) in pts.enumerated() {
    let q = NSPoint(x: 432 + p.0 * 330, y: 680 - p.1 * 330)
    i == 0 ? arrow.move(to: q) : arrow.line(to: q)
}
arrow.close(); arrow.lineJoinStyle = .round; arrow.lineWidth = 22
c(0x10261F).setStroke(); arrow.stroke(); c(0x10261F).setFill(); arrow.fill()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
