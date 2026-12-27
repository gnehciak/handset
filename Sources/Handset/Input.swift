import AppKit
import IOKit.pwr_mgt

/// Turns phone messages into mouse, scroll and key events. Runs on Server.queue.
final class Input {
    /// HANDSET_DRY=1 prints events instead of posting them, for tests.
    static let dry = ProcessInfo.processInfo.environment["HANDSET_DRY"] != nil

    private let source = CGEventSource(stateID: .hidSystemState)
    let laser = Laser()

    private var point = CGPoint.zero
    private var held: [Int: Client] = [:]        // mouse buttons that are down, and whose they are
    private var laserOwner: Client?
    private var clickCount = 1
    private var lastDown = Date.distantPast, lastDownAt = CGPoint.zero, lastButton = 0

    // MARK: Messages

    func handle(_ client: Client, _ m: [Any]) {
        func num(_ i: Int) -> Double {
            guard m.count > i, let n = (m[i] as? NSNumber)?.doubleValue, n.isFinite else { return 0 }
            return max(-4000, min(4000, n))
        }
        func str(_ i: Int) -> String { m.count > i ? m[i] as? String ?? "" : "" }
        wake()
        switch m[0] as? String {
        case "m": move(num(1), num(2), ms: num(3))
        case "d": down(Int(num(1)), single: num(2) == 1, mods: str(3), client)
        case "u": up(Int(num(1)))
        case "s": scroll(num(1), num(2), phase: str(3), vx: num(4), vy: num(5))
        case "k": key(str(1), mods: str(2))
        case "t": type(String(str(1).prefix(20000)))
        case "x": for _ in 0..<max(0, min(500, Int(num(1)))) { key("delete", mods: "") }
        case "g": swipe(str(1))
        case "a": media(str(1))
        case "p": slides(str(1))
        case "lag": Lag.note(rtt: num(1), frame: num(2))
        case "l":
            laserOwner = num(1) == 1 ? client : nil
            laser.show(num(1) == 1)
        case "lm":
            let g = gain(num(1), num(2), ms: num(3)) * 1.3
            laser.move(num(1) * g, num(2) * g)
        default: break
        }
    }

    /// A phone that drops out mid-drag must not leave the button down.
    func release(_ client: Client) {
        for (b, c) in held where c === client { up(b) }
        if laserOwner === client { laserOwner = nil; laser.show(false) }
    }

    private func post(_ e: CGEvent?, _ what: @autoclosure () -> String) {
        if Input.dry { print(what()); fflush(stdout) } else { e?.post(tap: .cghidEventTap) }
    }

    private var lastWake = Date.distantPast
    private func wake() {
        guard Date().timeIntervalSince(lastWake) > 20, !Input.dry else { return }
        lastWake = Date()
        var id: IOPMAssertionID = 0
        IOPMAssertionDeclareUserActivity("Handset" as CFString, kIOPMUserActiveLocal, &id)
    }

    // MARK: Pointer

    /// Slow movement is precise, quick movement covers the screen.
    private func gain(_ dx: Double, _ dy: Double, ms: Double) -> Double {
        let speed = hypot(dx, dy) / max(4, min(60, ms))          // px per ms on the phone
        return Prefs.tracking * (0.9 + 2.6 * min(1, pow(speed / 1.6, 1.2)))
    }

    private func sync() {
        // Right after a move macOS still reports the old position, and believing it throws the move away.
        // So ask only after a pause, in case the Mac's own mouse has moved the pointer since.
        guard !Input.dry, Date().timeIntervalSince(lastMove) > 0.25, let now = CGEvent(source: nil)?.location else { return }
        point = now
    }

    private func move(_ dx: Double, _ dy: Double, ms: Double) {
        stopMomentum()
        let g = gain(dx, dy, ms: ms)
        owedX += dx * g; owedY += dy * g
        guard glide == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: Server.queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(8), leeway: .milliseconds(1))
        t.setEventHandler { [weak self] in self?.pay() }
        glide = t
        t.resume()
    }

    // Movement still to be shown. Most of it goes out on each tick, so steady movement feels immediate
    // and a bunch that was held up on the network glides instead of jumping.
    private var owedX = 0.0, owedY = 0.0, idleTicks = 0
    private var glide: DispatchSourceTimer?
    private var lastMove = Date.distantPast

    private func pay(all: Bool = false) {
        guard owedX != 0 || owedY != 0 else {
            idleTicks += 1
            if idleTicks > 12 { glide?.cancel(); glide = nil; idleTicks = 0 }
            return
        }
        idleTicks = 0
        let part = all || hypot(owedX, owedY) < 3 ? 1 : 0.6
        let dx = owedX * part, dy = owedY * part
        owedX -= dx; owedY -= dy
        step(dx, dy)
    }

    private func step(_ dx: Double, _ dy: Double) {
        sync()
        lastMove = Date()
        let to = Screens.clamp(CGPoint(x: point.x + dx, y: point.y + dy), from: point)
        let button = held.keys.min()
        let type: CGEventType = button == 0 ? .leftMouseDragged : button == 1 ? .rightMouseDragged : button != nil ? .otherMouseDragged : .mouseMoved
        let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: to, mouseButton: CGMouseButton(rawValue: UInt32(button ?? 0))!)
        e?.setIntegerValueField(.mouseEventDeltaX, value: Int64((to.x - point.x).rounded()))
        e?.setIntegerValueField(.mouseEventDeltaY, value: Int64((to.y - point.y).rounded()))
        if button != nil { e?.setIntegerValueField(.mouseEventClickState, value: Int64(clickCount)) }
        point = to
        post(e, "\(button == nil ? "move" : "drag") \(Int(dx.rounded())) \(Int(dy.rounded()))")
    }

    private func down(_ b: Int, single: Bool, mods: String, _ client: Client) {
        guard (0...2).contains(b), held[b] == nil else { return }
        stopMomentum()
        pay(all: true)
        sync()
        let quick = Date().timeIntervalSince(lastDown) < NSEvent.doubleClickInterval
        let near = hypot(point.x - lastDownAt.x, point.y - lastDownAt.y) < 6
        clickCount = quick && near && b == lastButton && !single ? clickCount % 3 + 1 : 1
        lastDown = Date(); lastDownAt = point; lastButton = b
        held[b] = client
        button(b, true, flags(mods))
    }

    private func up(_ b: Int) {
        guard held[b] != nil else { return }
        pay(all: true)                       // while still held, so it ends as a drag
        held[b] = nil
        sync()
        button(b, false, [])
    }

    private func button(_ b: Int, _ isDown: Bool, _ flags: CGEventFlags) {
        let types: [(CGEventType, CGEventType)] = [(.leftMouseDown, .leftMouseUp), (.rightMouseDown, .rightMouseUp), (.otherMouseDown, .otherMouseUp)]
        let e = CGEvent(mouseEventSource: source, mouseType: isDown ? types[b].0 : types[b].1, mouseCursorPosition: point, mouseButton: CGMouseButton(rawValue: UInt32(b))!)
        e?.setIntegerValueField(.mouseEventClickState, value: Int64(clickCount))
        if !flags.isEmpty { e?.flags = flags }
        post(e, "\(isDown ? "down" : "up") \(b) x\(clickCount) \(flags.rawValue)")
    }

    // MARK: Scrolling

    private var momentum: DispatchSourceTimer?
    private var restX = 0.0, restY = 0.0

    private func scroll(_ dx: Double, _ dy: Double, phase: String, vx: Double, vy: Double) {
        let k = Prefs.scrolling * (Prefs.natural ? 1 : -1)
        switch phase {
        case "b": stopMomentum(); restX = 0; restY = 0; wheel(dx * k, dy * k, scroll: 1, momentum: 0)
        case "c": wheel(dx * k, dy * k, scroll: 2, momentum: 0)
        default:
            wheel(0, 0, scroll: 4, momentum: 0)
            if hypot(vx, vy) > 0.15 { coast(vx * k, vy * k) }
        }
    }

    /// Carries on after the fingers lift, as a trackpad does. Velocity is px per ms.
    private func coast(_ vx: Double, _ vy: Double) {
        var vx = max(-8, min(8, vx)), vy = max(-8, min(8, vy)), first = true, last = DispatchTime.now().uptimeNanoseconds
        let t = DispatchSource.makeTimerSource(queue: Server.queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(8), leeway: .milliseconds(1))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            // By the clock, not by the tick: a busy Mac delivers ticks late.
            let now = DispatchTime.now().uptimeNanoseconds
            let ms = first ? 8 : min(100, Double(now - last) / 1e6)
            last = now
            self.wheel(vx * ms, vy * ms, scroll: 0, momentum: first ? 1 : 2)
            first = false
            let slow = pow(0.978, ms / 8)
            vx *= slow; vy *= slow
            if hypot(vx, vy) < 0.03 { self.stopMomentum() }
        }
        momentum = t
        t.resume()
    }

    private func stopMomentum() {
        guard let t = momentum else { return }
        t.cancel(); momentum = nil
        wheel(0, 0, scroll: 0, momentum: 3)
    }

    private func wheel(_ dx: Double, _ dy: Double, scroll: Int64, momentum: Int64) {
        restX += dx; restY += dy
        let x = restX.rounded(.towardZero), y = restY.rounded(.towardZero)
        restX -= x; restY -= y
        let e = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: Int32(y), wheel2: Int32(x), wheel3: 0)
        e?.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        e?.setIntegerValueField(.scrollWheelEventScrollPhase, value: scroll)
        e?.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        post(e, "scroll \(Int(x)) \(Int(y)) phase \(scroll) momentum \(momentum)")
    }

    // MARK: Keys

    private static let codes: [String: CGKeyCode] = {
        var c: [String: CGKeyCode] = [
            "return": 36, "tab": 48, "space": 49, "delete": 51, "escape": 53, "left": 123, "right": 124, "down": 125, "up": 126,
            "home": 115, "end": 119, "pageup": 116, "pagedown": 121, "forwarddelete": 117, "f5": 96,
            "-": 27, "=": 24, "[": 33, "]": 30, "\\": 42, ";": 41, "'": 39, ",": 43, ".": 47, "/": 44, "`": 50, " ": 49]
        for (ch, code) in zip("asdfhgzxcv", [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]) { c[String(ch)] = CGKeyCode(code) }
        for (ch, code) in zip("bqweryt", [11, 12, 13, 14, 15, 16, 17]) { c[String(ch)] = CGKeyCode(code) }
        for (ch, code) in zip("1234657980", [18, 19, 20, 21, 22, 23, 26, 28, 25, 29]) { c[String(ch)] = CGKeyCode(code) }
        for (ch, code) in zip("ouiplkjnm", [31, 32, 34, 35, 37, 40, 38, 45, 46]) { c[String(ch)] = CGKeyCode(code) }
        return c
    }()
    private static let shifted: [Character: String] = Dictionary(uniqueKeysWithValues: zip("~!@#$%^&*()_+{}|:\"<>?", "`1234567890-=[]\\;',./".map(String.init)))

    private static let modKeys: [(Character, CGKeyCode, CGEventFlags)] = [
        ("c", 59, .maskControl), ("o", 58, .maskAlternate), ("s", 56, .maskShift), ("m", 55, .maskCommand)]

    /// Modifiers travel as letters: c control, o option, s shift, m command.
    private func flags(_ mods: String) -> CGEventFlags {
        Input.modKeys.reduce(into: CGEventFlags()) { if mods.contains($1.0) { $0.insert($1.2) } }
    }

    /// Modifier keys go down and up around the key, so app switchers and shortcut utilities see a real chord.
    func key(_ name: String, mods: String) {
        var mods = mods, name = name
        if name.count == 1, let ch = name.first {
            if let base = Input.shifted[ch] { name = base; mods += "s" }
            else if ch.isUppercase { name = name.lowercased(); mods += "s" }
        }
        guard let code = Input.codes[name] else { return type(name) }
        var on = CGEventFlags()
        let used = Input.modKeys.filter { mods.contains($0.0) }
        for k in used { on.insert(k.2); modifier(k.1, true, on) }
        // Arrows carry these flags on a real keyboard, and system shortcuts such as ⌃→ check for them.
        let extra: CGEventFlags = (123...126).contains(code) ? [.maskNumericPad, .maskSecondaryFn] : []
        for isDown in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: isDown)
            e?.flags = on.union(extra)
            post(e, isDown ? "key \(mods.isEmpty ? "" : mods + "+")\(name)" : "keyup")
        }
        for k in used.reversed() { on.remove(k.2); modifier(k.1, false, on) }
    }

    private func modifier(_ code: CGKeyCode, _ isDown: Bool, _ flags: CGEventFlags) {
        let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: isDown)
        e?.flags = flags
        post(e, "mod \(code) \(isDown ? "down" : "up")")
    }

    func type(_ text: String) {
        for ch in text {
            switch ch {
            case "\n", "\r", "\r\n": key("return", mods: "")
            case "\t": key("tab", mods: "")
            default:
                // The string decides what is typed; the key code is there for apps that look at it.
                let shift = Input.shifted[ch] != nil || ch.isUppercase
                let code = Input.codes[Input.shifted[ch] ?? ch.lowercased()] ?? 0
                let units = Array(String(ch).utf16)
                for isDown in [true, false] {
                    let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: isDown)
                    e?.flags = shift ? .maskShift : []
                    e?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                    post(e, isDown ? "type \(ch)" : "keyup")
                }
                if !Input.dry && text.count > 40 { usleep(1500) }        // long pastes outrun some apps
            }
        }
    }

    // MARK: Gestures, media, slides

    private func swipe(_ way: String) {
        switch way {
        case "left": key("right", mods: "c")
        case "right": key("left", mods: "c")
        case "down": key("down", mods: "c")
        case "up":
            if Input.dry { print("mission control"); fflush(stdout) }
            else { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app")) }
        case "in": key("=", mods: "m")
        case "out": key("-", mods: "m")
        default: break
        }
    }

    private func media(_ what: String) {
        let keys: [String: Int] = ["volup": 0, "voldown": 1, "brightup": 2, "brightdown": 3, "mute": 7, "play": 16, "next": 17, "prev": 18]
        guard let k = keys[what] else { return }
        if Input.dry { print("media \(what)"); fflush(stdout); return }
        DispatchQueue.main.async {
            for state in [0xA, 0xB] {
                NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                                   timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: k << 16 | state << 8, data2: -1)?
                    .cgEvent?.post(tap: .cghidEventTap)
            }
        }
    }

    private func slides(_ what: String) {
        switch what {
        case "next": key("right", mods: "")
        case "prev": key("left", mods: "")
        case "black": key("b", mods: "")
        case "end": key("escape", mods: "")
        case "play":
            // Play from the current slide, in whichever app is in front.
            switch NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "" {
            case "com.apple.iWork.Keynote", "com.apple.Keynote": key("p", mods: "om")
            case "com.apple.Preview": key("f", mods: "sm")
            case "org.libreoffice.script": key("f5", mods: "s")
            default: key("return", mods: "m")                            // PowerPoint, and Google Slides in a browser
            }
        default: break
        }
    }
}

enum Screens {
    static func bounds() -> [CGRect] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &n)
        return ids.prefix(Int(n)).map(CGDisplayBounds)
    }

    /// Lets the pointer cross between displays but not leave them.
    static func clamp(_ p: CGPoint, from: CGPoint) -> CGPoint {
        let all = bounds()
        if all.contains(where: { $0.contains(p) }) { return p }
        guard let r = all.first(where: { $0.contains(from) }) ?? all.first else { return p }
        return CGPoint(x: min(max(p.x, r.minX), r.maxX - 1), y: min(max(p.y, r.minY), r.maxY - 1))
    }
}

/// Slow moments, as the phone saw them, in ~/Library/Logs/Handset.log. Timings only.
enum Lag {
    private static let url = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/Handset.log")

    static func note(rtt: Double, frame: Double) {
        guard !Input.dry else { return }
        let line = Data("\(ISO8601DateFormatter().string(from: Date())) round trip \(Int(rtt)) ms, longest page freeze \(Int(frame)) ms\n".utf8)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        if size < 500_000, let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line); try? h.close() }
        else { try? line.write(to: url) }
    }
}
