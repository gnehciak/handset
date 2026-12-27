import AppKit
import CoreImage.CIFilterBuiltins
import Network
import ServiceManagement
import SwiftUI

final class Model: ObservableObject {
    @Published var addresses: [Address] = []
    @Published var picked: Address?
    @Published var port: UInt16?
    @Published var phones: [String] = []
    @Published var trusted = true
    @Published var key = Data()

    var link: String? {
        guard let port, let picked else { return nil }
        let k = key.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return "http://\(picked.ip):\(port)/#\(k)"
    }

    func refresh() {
        let now = Address.all()
        guard now != addresses else { return }
        addresses = now
        picked = now.first { $0.name == picked?.name } ?? now.first
    }
}

struct ConnectView: View {
    @ObservedObject var model: Model
    let openSettings: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            if let link = model.link, let qr = Self.code(link) {
                Image(nsImage: qr).interpolation(.none).resizable().frame(width: 232, height: 232)
                    .padding(12).background(Color.white).clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityLabel("QR code")
                    .contextMenu {
                        Button("Copy Link") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(link, forType: .string)
                        }
                    }
            } else {
                Text("No Network").foregroundStyle(.secondary).frame(width: 256, height: 256)
            }
            if model.addresses.count > 1 {
                Picker("Network", selection: $model.picked) {
                    ForEach(model.addresses, id: \.self) { Text($0.name).tag(Optional($0)) }
                }.fixedSize()
            }
            if !model.trusted {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    Text("Accessibility is off")
                    Button("Turn On…", action: openSettings)
                }
            } else if !model.phones.isEmpty {
                Label("\(model.phones.joined(separator: ", ")) connected", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Text("Scan with your phone’s camera").foregroundStyle(.secondary)
            }
        }
        .padding(24)
        .frame(width: 320)
    }

    static func code(_ s: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(s.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 16, y: 16)), let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return NSImage(cgImage: cg, size: out.extent.size)
    }
}

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    let model = Model()
    let input = Input()
    var server: Server!
    var item: NSStatusItem!
    var window: NSWindow?
    var activity: NSObjectProtocol?
    let monitor = NWPathMonitor()
    let updater = Updater()
    var installed = false

    func applicationDidFinishLaunching(_ n: Notification) {
        Prefs.load()
        model.key = KeyFile.load()
        server = Server(key: model.key)
        let mac = Host.current().localizedName ?? "Mac"
        server.greeting = { ["t": "hello", "mac": mac, "settings": Prefs.all, "app": NSWorkspace.shared.frontmostApplication?.localizedName ?? ""] }
        server.onMessage = { [input, server] client, m in
            if m[0] as? String == "set" {
                guard m.count == 3, let name = m[1] as? String else { return }
                Prefs.set(name, m[2])
                server!.broadcast(["t": "settings", "settings": Prefs.all], except: client)
            } else { input.handle(client, m) }
        }
        server.onGone = { [input] in input.release($0) }
        server.onChange = { [weak self] in self?.phones($0) }
        server.onPort = { [weak self] in
            self?.model.port = $0
            if let self, Input.dry { print("link \(self.model.link ?? "none")"); fflush(stdout) }
        }
        model.refresh()
        monitor.pathUpdateHandler = { [weak self] _ in self?.model.refresh() }
        monitor.start(queue: .main)
        let port = ProcessInfo.processInfo.environment["HANDSET_PORT"].flatMap(UInt16.init) ?? Server.basePort
        Server.queue.async { self.server.start(port: port) }

        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.server.broadcast(["t": "app", "app": a?.localizedName ?? ""])
        }

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        icon()

        checkTrust()
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.checkTrust() }
        // Opened at login it stays quiet; opened by hand, or not set up yet, it shows the code.
        let atLogin = NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        let quiet = atLogin || CommandLine.arguments.contains("--quiet")
        if !Input.dry && (!quiet || !model.trusted) { connect() }
        if !Input.dry {
            updater.start()
            Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.updateIfIdle() }
        }
        if let out = ProcessInfo.processInfo.environment["HANDSET_WINDOWSHOT"] { shoot(out) }
    }

    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { connect(); return false }

    func applicationWillTerminate(_ n: Notification) {
        if !installed && !Input.dry { _ = updater.install() }
    }

    /// A downloaded update goes in while no phone is connected and the window is closed.
    private func updateIfIdle() {
        guard updater.hasUpdate, model.phones.isEmpty, window == nil, updater.install() else { return }
        installed = true
        updater.relaunchAfterExit(args: ["--quiet"])
        NSApp.terminate(nil)
    }

    @objc func checkForUpdates() { updater.check { [weak self] in self?.updateIfIdle() } }

    private func checkTrust() {
        let now = AXIsProcessTrusted()
        if now != model.trusted { model.trusted = now; icon() }
    }

    private func phones(_ names: [String]) {
        model.phones = names
        icon()
        if names.isEmpty {
            if let a = activity { ProcessInfo.processInfo.endActivity(a); activity = nil }
        } else if activity == nil {
            // Keeps macOS from napping the app, which makes the pointer stutter.
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "Phone connected")
        }
    }

    private func icon() {
        let name = !model.trusted ? "exclamationmark.triangle" : model.phones.isEmpty ? "iphone" : "iphone.radiowaves.left.and.right"
        item.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "Handset")
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for p in model.phones { menu.addItem(withTitle: p, action: nil, keyEquivalent: "").image = NSImage(systemSymbolName: "iphone", accessibilityDescription: nil) }
        if !model.phones.isEmpty { menu.addItem(.separator()) }
        func add(_ t: String, _ a: Selector, _ k: String = "") -> NSMenuItem {
            let i = menu.addItem(withTitle: t, action: a, keyEquivalent: k); i.target = self; return i
        }
        if !model.trusted { _ = add("Turn On Accessibility…", #selector(openAccessibility)) }
        _ = add("Connect a Phone…", #selector(connect))
        if !model.phones.isEmpty { _ = add("Disconnect", #selector(disconnect)) }
        let new = add("New Code", #selector(newCode))
        new.toolTip = "Phones that used the old code have to scan again"
        menu.addItem(.separator())
        add("Open at Login", #selector(toggleLogin)).state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle: "Handset \(appVersion)" + (updater.status.isEmpty ? "" : " (\(updater.status))"), action: nil, keyEquivalent: "")
        if updater.canUpdate { _ = add("Check for Updates", #selector(checkForUpdates)) }
        menu.addItem(withTitle: "Quit Handset", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc func connect() {
        model.refresh()
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: ConnectView(model: model) { [weak self] in self?.openAccessibility() }))
            w.title = "Handset"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ n: Notification) { window = nil }

    @objc func disconnect() { server.disconnectAll() }

    @objc func newCode() {
        model.key = KeyFile.renew()
        server.replaceKey(model.key)
        connect()
    }

    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch { NSAlert(error: error).runModal() }
    }

    @objc func openAccessibility() {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    /// Draws the window to a PNG without putting it on screen.
    private func shoot(_ path: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in
            let v = NSHostingView(rootView: ConnectView(model: model) {})
            v.frame = NSRect(origin: .zero, size: v.fittingSize)
            let w = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.contentView = v
            v.layoutSubtreeIfNeeded()
            let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
