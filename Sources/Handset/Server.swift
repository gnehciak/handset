import CryptoKit
import Foundation
import Network

/// Serves the phone page and one encrypted WebSocket per phone, on a single port.
/// Everything here, and all input, runs on `queue`.
final class Server {
    static let queue = DispatchQueue(label: "handset.net", qos: .userInteractive)
    static let basePort: UInt16 = 47800

    var onMessage: ((Client, [Any]) -> Void)?
    var onGone: ((Client) -> Void)?
    var onChange: (([String]) -> Void)?      // names of the connected phones, on the main queue
    var onPort: ((UInt16?) -> Void)?         // on the main queue
    var greeting: () -> [String: Any] = { [:] }

    private var listener: NWListener?
    private var clients: [ObjectIdentifier: Client] = [:]
    private(set) var key: Data

    init(key: Data) { self.key = key }

    func start(port: UInt16 = Server.basePort) {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        let params = NWParameters(tls: nil, tcp: tcp)
        params.allowLocalEndpointReuse = true
        guard let l = try? NWListener(using: params, on: NWEndpoint.Port(rawValue: port)!) else { return retry(port) }
        listener = l
        l.newConnectionHandler = { [weak self] conn in
            guard let self, self.clients.count < 64 else { conn.cancel(); return }
            let c = Client(conn, server: self)
            self.clients[ObjectIdentifier(c)] = c
            c.start()
        }
        l.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready: DispatchQueue.main.async { self?.onPort?(port) }
            case .failed: self?.listener?.cancel(); self?.retry(port)
            default: break
            }
        }
        l.start(queue: Server.queue)
    }

    /// The port is fixed so a saved page keeps working; the next few are tried only if something else has it.
    private func retry(_ port: UInt16) {
        DispatchQueue.main.async { self.onPort?(nil) }
        let next = port >= Server.basePort + 9 ? Server.basePort : port + 1
        Server.queue.asyncAfter(deadline: .now() + 1) { self.start(port: next) }
    }

    func replaceKey(_ new: Data) {
        Server.queue.async {
            self.key = new
            for c in self.clients.values { c.close(code: 4001) }
        }
    }

    func disconnectAll() {
        Server.queue.async { for c in self.clients.values { c.close(code: 4002) } }
    }

    func broadcast(_ obj: [String: Any], except: Client? = nil) {
        Server.queue.async { for c in self.clients.values where c.name != nil && c !== except { c.send(obj) } }
    }

    fileprivate func changed() {
        let names = clients.values.compactMap(\.name).sorted()
        DispatchQueue.main.async { self.onChange?(names) }
    }

    fileprivate func gone(_ c: Client) {
        guard clients.removeValue(forKey: ObjectIdentifier(c)) != nil else { return }
        if c.name != nil { onGone?(c); changed() }
    }

    // MARK: Files

    private static let types = ["html": "text/html; charset=utf-8", "js": "text/javascript; charset=utf-8",
                                "css": "text/css; charset=utf-8", "png": "image/png"]
    private static let routes = ["/": "index.html", "/app.css": "app.css", "/app.js": "app.js", "/secure.js": "secure.js",
                                 "/awake.js": "awake.js", "/icon.png": "icon.png",
                                 "/apple-touch-icon.png": "icon.png", "/favicon.ico": "icon.png"]

    fileprivate func file(_ path: String) -> (Data, String)? {
        guard let name = Server.routes[path], let dir = Bundle.main.resourceURL?.appendingPathComponent("web"),
              let data = try? Data(contentsOf: dir.appendingPathComponent(name)) else { return nil }
        return (data, Server.types[(name as NSString).pathExtension]!)
    }
}

/// One TCP connection: either a page request or a phone.
final class Client {
    private let conn: NWConnection
    private unowned let server: Server
    private var buffer = Data()
    private var isSocket = false
    private var closed = false
    private(set) var name: String?           // set once the phone has proved it has the key

    private let serverNonce = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
    private var inKey: SymmetricKey?, outKey: SymmetricKey?
    private var inCount: UInt64 = 0, outCount: UInt64 = 0
    private var lastHeard = Date()

    init(_ conn: NWConnection, server: Server) { self.conn = conn; self.server = server }

    func start() {
        conn.stateUpdateHandler = { [self] state in
            switch state {
            case .failed, .cancelled: finish()
            default: break
            }
        }
        conn.start(queue: Server.queue)
        read()
        // Anything that hasn't proved itself in ten seconds is dropped.
        Server.queue.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, self.name == nil else { return }
            self.finish()
        }
        watch()
    }

    /// The page pings every 2 s, so silence means the phone has locked or left.
    private func watch() {
        Server.queue.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, !self.closed else { return }
            if self.name != nil, Date().timeIntervalSince(self.lastHeard) > 8 { self.finish() } else { self.watch() }
        }
    }

    private func finish() {
        guard !closed else { return }
        closed = true
        conn.cancel()
        server.gone(self)
    }

    private func read() {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self, !self.closed else { return }
            if let data { self.buffer.append(data) }
            if self.isSocket { self.frames() } else { self.request() }
            if done || error != nil { self.finish() } else if !self.closed { self.read() }
        }
    }

    // MARK: HTTP

    private func request() {
        guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
            if buffer.count > 16384 { finish() }
            return
        }
        let head = String(decoding: buffer[buffer.startIndex..<end.lowerBound], as: UTF8.self)
        buffer = Data(buffer[end.upperBound...])
        var lines = head.components(separatedBy: "\r\n")
        let parts = lines.removeFirst().split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET" || parts[0] == "HEAD" else { return respond(405, Data(), "text/plain") }
        var headers: [String: String] = [:]
        for l in lines {
            guard let i = l.firstIndex(of: ":") else { continue }
            headers[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
        }
        let path = String(parts[1].split(separator: "?", omittingEmptySubsequences: false)[0])

        if path == "/ws" {
            guard headers["upgrade"]?.lowercased() == "websocket", let k = headers["sec-websocket-key"] else {
                return respond(400, Data(), "text/plain")
            }
            let accept = Data(Insecure.SHA1.hash(data: Data((k + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
            raw(Data("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n".utf8))
            isSocket = true
            frame(2, serverNonce)
            if !buffer.isEmpty { frames() }
            return
        }
        if let (data, type) = server.file(path) { respond(200, data, type, head: parts[0] == "HEAD") } else { respond(404, Data(), "text/plain") }
    }

    private func respond(_ code: Int, _ body: Data, _ type: String, head: Bool = false) {
        let h = """
        HTTP/1.1 \(code) \(code == 200 ? "OK" : "Error")\r
        Content-Type: \(type)\r
        Content-Length: \(body.count)\r
        Cache-Control: no-cache\r
        X-Content-Type-Options: nosniff\r
        X-Frame-Options: DENY\r
        Referrer-Policy: no-referrer\r
        Connection: close\r
        \r

        """
        conn.send(content: Data(h.utf8) + (head ? Data() : body), completion: .contentProcessed { [weak self] _ in self?.finish() })
    }

    private func raw(_ data: Data) { conn.send(content: data, completion: .contentProcessed { _ in }) }

    // MARK: WebSocket

    private func frame(_ opcode: UInt8, _ payload: Data) {
        var out = Data([0x80 | opcode])
        if payload.count < 126 { out.append(UInt8(payload.count)) } else {
            out.append(126)
            out.append(UInt8(payload.count >> 8 & 255))
            out.append(UInt8(payload.count & 255))
        }
        raw(out + payload)
    }

    private func frames() {
        while !closed {
            let b = [UInt8](buffer.prefix(14))
            guard b.count >= 2 else { return }
            var len = Int(b[1] & 127), at = 2
            if len == 126 {
                guard b.count >= 4 else { return }
                len = Int(b[2]) << 8 | Int(b[3]); at = 4
            } else if len == 127 { return finish() }
            // The page only ever sends whole, masked frames.
            guard b[0] & 0x80 != 0, b[1] & 0x80 != 0 else { return finish() }
            guard buffer.count >= at + 4 + len else { return }
            let mask = Array(b[at..<at + 4])
            let start = buffer.startIndex + at + 4
            var body = [UInt8](buffer[start..<start + len])
            for i in body.indices { body[i] ^= mask[i & 3] }
            buffer = Data(buffer[(start + len)...])
            switch b[0] & 15 {
            case 2: receive(Data(body))
            case 8: finish()
            case 9: frame(10, Data(body))
            case 10: break
            default: finish()
            }
        }
    }

    func close(code: UInt16) {
        guard isSocket, !closed else { return finish() }
        frame(8, Data([UInt8(code >> 8), UInt8(code & 255)]))
        Server.queue.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.finish() }
    }

    // MARK: Encryption

    private func nonce(_ n: UInt64) -> ChaChaPoly.Nonce {
        var d = Data(count: 4)
        withUnsafeBytes(of: n.littleEndian) { d.append(contentsOf: $0) }
        return try! ChaChaPoly.Nonce(data: d)
    }

    private func receive(_ data: Data) {
        var body = data
        if inKey == nil {
            guard data.count > 32 else { return close(code: 4001) }
            let seed = server.key + serverNonce + data.prefix(16)
            inKey = SymmetricKey(data: SHA256.hash(data: seed + Data("phone".utf8)))
            outKey = SymmetricKey(data: SHA256.hash(data: seed + Data("mac".utf8)))
            body = Data(data.dropFirst(16))
        }
        // The counter is the nonce, so a replayed, dropped or reordered message fails to open.
        guard body.count >= 16,
              let box = try? ChaChaPoly.SealedBox(nonce: nonce(inCount), ciphertext: body.dropLast(16), tag: body.suffix(16)),
              let plain = try? ChaChaPoly.open(box, using: inKey!),
              let msg = try? JSONSerialization.jsonObject(with: plain) as? [Any], let kind = msg.first as? String
        else { return close(code: 4001) }
        inCount += 1
        lastHeard = Date()
        if name == nil {
            guard kind == "hello" else { return finish() }
            name = String((msg.count > 1 ? msg[1] as? String : nil)?.prefix(40) ?? "Phone")
            send(server.greeting())
            server.changed()
        } else if kind == "ping" {
            send(["t": "pong"])
        } else {
            server.onMessage?(self, msg)
        }
    }

    func send(_ obj: [String: Any]) {
        guard let outKey, !closed, let json = try? JSONSerialization.data(withJSONObject: obj),
              let box = try? ChaChaPoly.seal(json, using: outKey, nonce: nonce(outCount)) else { return }
        outCount += 1
        frame(2, box.ciphertext + box.tag)
    }
}
