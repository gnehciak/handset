import AppKit

/// A red dot over everything. The real pointer stays put, so slideshow controls don't appear.
final class Laser {
    private var window: NSPanel?
    private var at: CGPoint?            // top-left origin, as CGEvent uses
    private var visible = false
    private let size: CGFloat = 64

    func show(_ on: Bool) {
        if Input.dry { print("laser \(on ? "on" : "off")"); fflush(stdout); return }
        DispatchQueue.main.async { [self] in
            visible = on
            if on {
                let w = window ?? make()
                window = w
                let all = Screens.bounds()
                // With a projector or second display attached, start there: that's where the slides are.
                let main = CGDisplayBounds(CGMainDisplayID())
                let r = all.first { $0 != main } ?? main
                if at == nil || !all.contains(where: { $0.contains(at!) }) { at = CGPoint(x: r.midX, y: r.midY) }
                place()
                w.orderFrontRegardless()
            }
            NSAnimationContext.runAnimationGroup { c in
                c.duration = on ? 0.08 : 0.2
                window?.animator().alphaValue = on ? 1 : 0
            } completionHandler: { [self] in if !visible { window?.orderOut(nil) } }
        }
    }

    func move(_ dx: Double, _ dy: Double) {
        if Input.dry { print("laser move"); fflush(stdout); return }
        DispatchQueue.main.async { [self] in
            guard visible, let p = at else { return }
            at = Screens.clamp(CGPoint(x: p.x + dx, y: p.y + dy), from: p)
            place()
        }
    }

    private func place() {
        guard let at else { return }
        let h = CGDisplayBounds(CGMainDisplayID()).height
        window?.setFrameOrigin(NSPoint(x: at.x - size / 2, y: h - at.y - size / 2))
    }

    private func make() -> NSPanel {
        let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: size, height: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.level = .screenSaver
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.hidesOnDeactivate = false
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        w.alphaValue = 0
        let v = NSView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        v.wantsLayer = true
        let g = CAGradientLayer()
        g.type = .radial
        g.frame = v.bounds
        g.startPoint = CGPoint(x: 0.5, y: 0.5)
        g.endPoint = CGPoint(x: 1, y: 1)
        let red = NSColor(srgbRed: 1, green: 0.08, blue: 0.06, alpha: 1)
        g.colors = [NSColor(srgbRed: 1, green: 0.75, blue: 0.7, alpha: 1), red, red, red.withAlphaComponent(0.35), red.withAlphaComponent(0)].map(\.cgColor)
        g.locations = [0, 0.14, 0.26, 0.32, 1]
        v.layer?.addSublayer(g)
        w.contentView = v
        return w
    }
}
