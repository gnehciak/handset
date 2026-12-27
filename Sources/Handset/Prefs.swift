import Foundation

/// Kept on the Mac, so every phone gets the same settings.
enum Prefs {
    private static let d = UserDefaults.standard
    static var tracking = 1.0, scrolling = 1.0, natural = true, tap = true, autocorrect = true, awake = true

    static func load() {
        d.register(defaults: ["tracking": 1.0, "scrolling": 1.0, "natural": true, "tap": true, "autocorrect": true, "awake": true])
        tracking = d.double(forKey: "tracking"); scrolling = d.double(forKey: "scrolling")
        natural = d.bool(forKey: "natural"); tap = d.bool(forKey: "tap")
        autocorrect = d.bool(forKey: "autocorrect"); awake = d.bool(forKey: "awake")
    }

    static var all: [String: Any] {
        ["tracking": tracking, "scrolling": scrolling, "natural": natural, "tap": tap, "autocorrect": autocorrect, "awake": awake]
    }

    static func set(_ name: String, _ value: Any) {
        guard let n = value as? NSNumber else { return }
        switch name {
        case "tracking", "scrolling": d.set(max(0.3, min(3, n.doubleValue)), forKey: name)
        case "natural", "tap", "autocorrect", "awake": d.set(n.boolValue, forKey: name)
        default: return
        }
        load()
    }
}

/// The pairing key, readable only by this user.
enum KeyFile {
    private static var url: URL {
        if let p = ProcessInfo.processInfo.environment["HANDSET_KEYFILE"] { return URL(fileURLWithPath: p) }
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Handset")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir.appendingPathComponent("key")
    }

    static func load() -> Data {
        if let d = try? Data(contentsOf: url), d.count == 16 { return d }
        return renew()
    }

    static func renew() -> Data {
        var g = SystemRandomNumberGenerator()
        let d = Data((0..<16).map { _ in UInt8.random(in: 0...255, using: &g) })
        try? FileManager.default.removeItem(at: url)
        FileManager.default.createFile(atPath: url.path, contents: d, attributes: [.posixPermissions: 0o600])
        return d
    }
}
