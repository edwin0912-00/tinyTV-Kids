// Local-only HTTP server for the app's original chooser, thumbnail, and Range-based local video player.
import AppKit
import Network
import TinyTVKidsCore

final class PhoneServer {
    private var listener: NWListener?
    private let q = DispatchQueue(label: "tinytvkids.http")

    /// Tries the ports 8991...8999 and, for each, three ways of listening on loopback only (the Network framework of macOS 13 refused
    /// one of them with "address in use" on a Mac where nothing held the port; each way is tried until one reports ready).
    /// Returns when a listener is ready (or after 1.5 s on each try); Kids.apiPort is the port that works.
    @discardableResult
    func start() -> Bool {
        for port in UInt16(8991)...UInt16(8999) {
            guard let np = NWEndpoint.Port(rawValue: port) else { continue }
            for variant in 0..<3 {
                let p = NWParameters.tcp
                switch variant {
                case 0: p.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: np)                 // exactly 127.0.0.1:port
                case 1: p.requiredInterfaceType = .loopback                                                    // the port on lo0 only
                default: p.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: np); p.allowLocalEndpointReuse = true
                }
                guard let l = try? (variant == 1 ? NWListener(using: p, on: np) : NWListener(using: p)) else { continue }
                let ready = DispatchSemaphore(value: 0)
                let box = StateBox()
                l.newConnectionHandler = { [weak self] c in self?.serve(c) }
                l.stateUpdateHandler = { st in
                    switch st {
                    case .ready: if box.set(true) { ready.signal() }
                    case .failed(let e): NSLog("tinyTV Kids: listener %d/%d failed %@", Int(port), variant, "\(e)"); if box.set(false) { ready.signal() }
                    case .cancelled: break
                    default: break
                    }
                }
                l.start(queue: q)
                if ready.wait(timeout: .now() + 1.5) == .success, box.ok {
                    listener = l
                    Kids.apiPort = port
                    NSLog("tinyTV Kids local core: http://127.0.0.1:%d/kino (listener way %d)", Int(port), variant)
                    return true
                }
                l.cancel()
            }
        }
        NSLog("tinyTV Kids: no listener could be started on loopback")
        return false
    }

    /// One answer from a listener's state handler (ready or failed), set once.
    private final class StateBox: @unchecked Sendable {
        private let lock = NSLock(); private var done = false; private(set) var ok = false
        func set(_ v: Bool) -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; ok = v; return true }
    }

    private func serve(_ c: NWConnection) {
        c.start(queue: q)
        var buf = Data(), taken = false
        // A client that connects and never sends a whole request: 20 s to send it, then the socket goes.
        q.asyncAfter(deadline: .now() + 20) { if !taken { c.cancel() } }
        func read() {
            c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] d, _, done, err in
                guard let self else { return }
                if let d { buf.append(d) }
                if let req = Request(buf) { taken = true; self.handle(req, c); return }
                if done || err != nil || buf.count > 1_000_000 { c.cancel(); return }
                read()
            }
        }
        read()
    }

    private func handle(_ r: Request, _ c: NWConnection) {
        if r.isHead { Self.headLock.lock(); Self.heads.insert(ObjectIdentifier(c)); Self.headLock.unlock() }
        if r.method == "GET", ["/", "/index.html", "/kino", "/kino/"].contains(r.path) {
            let html = Bundle.module.url(forResource: "kino", withExtension: "html").flatMap { try? Data(contentsOf: $0) }
            return page(c, r, "text/html; charset=utf-8", html ?? Data("missing kino.html".utf8))
        }
        // Home-screen icon files (the page links them).
        if r.method == "GET", ["/icon-180.png", "/icon-512.png", "/apple-touch-icon.png", "/apple-touch-icon-precomposed.png", "/apple-touch-icon-180x180.png"].contains(r.path),
           let d = Bundle.module.url(forResource: r.path.contains("512") ? "icon-512" : "icon-180", withExtension: "png").flatMap({ try? Data(contentsOf: $0) }) {
            return reply(c, 200, "image/png", d)
        }
        // Local files are served with byte ranges so the original HTML5 player can seek.
        if r.method == "GET", r.path.hasPrefix("/lib/") {
            let id = String(r.path.dropFirst(5)).split(separator: ".").first.map(String.init) ?? ""
            guard id.count == 12, id.allSatisfy(\.isHexDigit), let it = LocalLibrary.shared.item(id) else { return reply(c, 404, "text/plain", Data("not found".utf8)) }
            if Schedule.shared.refusal() != nil { return reply(c, 403, "text/plain", Data("locked".utf8)) }   // sleep time or the limit used up
            let types = ["mp4": "video/mp4", "m4v": "video/x-m4v", "mov": "video/quicktime", "webm": "video/webm"]
            return sendFile(c, URL(fileURLWithPath: it.path), r.headers["range"], head: r.isHead, type: types[it.ext] ?? "application/octet-stream")
        }
        if r.method == "GET", r.path.hasPrefix("/thumb/") {
            let id = String(r.path.dropFirst(7)).split(separator: ".").first.map(String.init) ?? ""
            guard id.count == 12, id.allSatisfy(\.isHexDigit) else { return reply(c, 404, "text/plain", Data("not found".utf8)) }
            Task {
                if let d = await LocalLibrary.shared.thumb(id) { self.reply(c, 200, "image/jpeg", d) } else { self.reply(c, 404, "text/plain", Data("no frame".utf8)) }
            }
            return
        }
        guard r.path.hasPrefix("/api/") else { return reply(c, 404, "text/plain", Data("not found".utf8)) }
        let cmd = String(r.path.dropFirst(5))
        // Same-origin requests only; this API exists solely for the bundled page.
        if r.method == "POST", let o = r.headers["origin"] {
            let host = { (k: String) in r.headers[k]?.split(separator: ":").first.map { $0.lowercased() } }
            let from = URL(string: o)?.host?.lowercased()
            guard from != nil, from == host("host") || from == host("x-forwarded-host") else { return reply(c, 403, "text/plain", Data("origin".utf8)) }
        }
        if r.method == "GET", cmd == "version" {
            let t = [("kino", "html")].compactMap { n, e -> Double? in
                guard let u = Bundle.module.url(forResource: n, withExtension: e),
                      let a = try? FileManager.default.attributesOfItem(atPath: u.path), let d = a[.modificationDate] as? Date else { return nil }
                return d.timeIntervalSince1970
            }.max() ?? 0
            return reply(c, 200, "application/json", Data("{\"v\":\(Int(t))}".utf8))
        }
        let body = Self.finite((try? JSONSerialization.jsonObject(with: r.body)) as? [String: Any] ?? [:])
        if cmd.hasPrefix("kino/") {
            if cmd == "kino/clientlog" { return reply(c, 200, "application/json", Data("{}".utf8)) }
            Task { @MainActor in
                let res = await Kino.shared.handle(cmd, body)
                let d = PhoneServer.json(res)
                self.reply(c, 200, "application/json", d)
            }
            return
        }
        // The only other command: a cheap "is the core up" answer. Everything else is gone with the TV.
        if r.method == "GET", cmd == "state" { return reply(c, 200, "application/json", Data("{\"app\":\"tinyTV Kids\",\"offline\":true}".utf8)) }
        reply(c, 404, "text/plain", Data("unknown command".utf8))
    }

    /// A file with HTTP Range, streamed in 512 KB pieces (a film of 3 GB never sits in memory); 206 for a range, 416 for a bad one.
    private func sendFile(_ c: NWConnection, _ u: URL, _ range: String?, head: Bool, type: String) {
        _ = bodyFor(c, Data())   // a HEAD request's mark is cleared here: this path writes its own headers
        guard let fh = try? FileHandle(forReadingFrom: u),
              let size = (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? NSNumber)?.int64Value, size > 0 else {
            return reply(c, 404, "text/plain", Data("not found".utf8))
        }
        var a: Int64 = 0, b: Int64 = size - 1, partial = false
        if let r = range, r.lowercased().hasPrefix("bytes=") {
            let spec = r.dropFirst(6).split(separator: ",").first.map { $0.split(separator: "-", omittingEmptySubsequences: false) } ?? []
            if spec.count == 2, let x = Int64(spec[0].trimmingCharacters(in: .whitespaces)) { a = x; partial = true; if let y = Int64(spec[1].trimmingCharacters(in: .whitespaces)) { b = min(y, size - 1) } }
            else if spec.count == 2, spec[0].isEmpty, let n = Int64(spec[1]) { a = max(0, size - n); partial = true }
        }
        guard a <= b, a < size else {
            let h = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(size)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            try? fh.close()
            return c.send(content: Data(h.utf8), completion: .contentProcessed { _ in c.cancel() })
        }
        var h = "HTTP/1.1 \(partial ? "206 Partial Content" : "200 OK")\r\nContent-Type: \(type)\r\nContent-Length: \(b - a + 1)\r\nAccept-Ranges: bytes\r\n"
        if partial { h += "Content-Range: bytes \(a)-\(b)/\(size)\r\n" }
        h += "Cache-Control: no-store\r\nConnection: close\r\n\r\n"
        if head { try? fh.close(); return c.send(content: Data(h.utf8), completion: .contentProcessed { _ in c.cancel() }) }
        var pos = a
        func pump() {
            if pos > b { try? fh.close(); c.send(content: nil, isComplete: true, completion: .contentProcessed { _ in c.cancel() }); return }
            let n = Int(min(524_288, b - pos + 1))
            let chunk: Data? = autoreleasepool { try? fh.seek(toOffset: UInt64(pos)); return try? fh.read(upToCount: n) }
            guard let chunk, !chunk.isEmpty else { try? fh.close(); c.cancel(); return }
            pos += Int64(chunk.count)
            c.send(content: chunk, completion: .contentProcessed { err in if err != nil { try? fh.close(); c.cancel() } else { pump() } })
        }
        c.send(content: Data(h.utf8), completion: .contentProcessed { err in if err != nil { try? fh.close(); c.cancel() } else { pump() } })
    }

    /// Pages: an ETag turns a repeat open into a 304, and a client that takes gzip gets ~1/4 of the bytes. One gzip copy per content.
    private static let gzLock = NSLock(), headLock = NSLock()
    nonisolated(unsafe) private static var heads = Set<ObjectIdentifier>()
    /// A HEAD request gets the same headers and no body.
    private func bodyFor(_ c: NWConnection, _ d: Data) -> Data {
        Self.headLock.lock(); defer { Self.headLock.unlock() }
        return Self.heads.remove(ObjectIdentifier(c)) != nil ? Data() : d
    }
    nonisolated(unsafe) private static var gz: [String: Data] = [:]
    private func page(_ c: NWConnection, _ r: Request, _ type: String, _ d: Data) {
        let tag = "\"" + String(format: "%08x-%x", Gzip.crc32(d), d.count) + "\""
        if r.headers["if-none-match"] == tag {
            let h = "HTTP/1.1 304 Not Modified\r\nETag: \(tag)\r\nCache-Control: no-cache\r\nConnection: close\r\n\r\n"
            return c.send(content: Data(h.utf8), completion: .contentProcessed { _ in c.cancel() })
        }
        var body = d, enc = ""
        if (r.headers["accept-encoding"] ?? "").contains("gzip") {
            Self.gzLock.lock(); var z = Self.gz[tag]; Self.gzLock.unlock()
            if z == nil, let made = Gzip.gzip(d) { z = made; Self.gzLock.lock(); if Self.gz.count > 8 { Self.gz.removeAll() }; Self.gz[tag] = made; Self.gzLock.unlock() }
            if let z { body = z; enc = "Content-Encoding: gzip\r\nVary: Accept-Encoding\r\n" }
        }
        let h = "HTTP/1.1 200 OK\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\n\(enc)ETag: \(tag)\r\nCache-Control: no-cache\r\nConnection: close\r\n\r\n"
        c.send(content: Data(h.utf8) + bodyFor(c, body), completion: .contentProcessed { _ in c.cancel() })
    }

    private func reply(_ c: NWConnection, _ code: Int, _ type: String, _ body: Data) {
        let status = [200: "OK", 400: "Bad Request", 403: "Forbidden", 404: "Not Found"][code] ?? "OK"
        var h = "HTTP/1.1 \(code) \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\n"
        // Covers and icons may stay in the cache (a week); pages and API answers never.
        h += (code == 200 && type.hasPrefix("image/") ? "Cache-Control: public, max-age=604800" : "Cache-Control: no-store") + "\r\nConnection: close\r\n\r\n"
        c.send(content: Data(h.utf8) + bodyFor(c, body), completion: .contentProcessed { _ in c.cancel() })
    }
}

/// One HTTP/1.1 request, parsed once headers and the full Content-Length body have arrived.
private struct Request {
    let method: String, path: String, query: String, body: Data, agent: String, headers: [String: String], isHead: Bool
    init?(_ d: Data) {
        guard let end = d.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: d[d.startIndex..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let line = head.first?.split(separator: " ") ?? []
        guard line.count >= 2 else { return nil }
        let len = head.dropFirst().compactMap { h -> Int? in
            let p = h.split(separator: ":", maxSplits: 1)
            return p.count == 2 && p[0].lowercased() == "content-length" ? Int(p[1].trimmingCharacters(in: .whitespaces)) : nil
        }.first ?? 0
        // A bad length (negative, huge) must not crash the core.
        guard len >= 0, len <= 5_000_000, d.count - end.upperBound >= len else { return nil }
        agent = head.dropFirst().first { $0.lowercased().hasPrefix("user-agent:") }.map { String($0.dropFirst(11)).trimmingCharacters(in: .whitespaces) } ?? ""
        var hs: [String: String] = [:]
        for h in head.dropFirst() { let p = h.split(separator: ":", maxSplits: 1); if p.count == 2 { hs[p[0].lowercased()] = p[1].trimmingCharacters(in: .whitespaces) } }
        headers = hs
        isHead = line[0] == "HEAD"; method = isHead ? "GET" : String(line[0]); path = String(line[1].split(separator: "?").first ?? "/")
        query = line[1].split(separator: "?", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
        body = d.subdata(in: end.upperBound..<end.upperBound + len)
    }
}

extension PhoneServer {
    /// JSON for an answer or a file on disk. NaN and Infinity are not JSON: JSONSerialization does not throw a Swift error for them, it
    /// RAISES an Objective-C exception, and `try?` does not catch that. On macOS 13 AppKit swallows the exception inside the main-queue
    /// drain and the main queue then stays stuck for good (the window and every route that hops to the main actor freeze while the core
    /// still answers); on macOS 26 the app is killed. So every number is made finite first and `isValidJSONObject` decides before
    /// anything is serialized: whatever cannot be written becomes `{}` and the app lives on.
    nonisolated static func json(_ v: Any) -> Data { jsonData(v) ?? Data("{}".utf8) }
    /// The same for files: nil when the value cannot be written, so a data file is never overwritten by an empty answer.
    nonisolated static func jsonData(_ v: Any, pretty: Bool = false) -> Data? {
        let clean = sane(v)
        guard JSONSerialization.isValidJSONObject(clean) else { return nil }
        return try? JSONSerialization.data(withJSONObject: clean, options: pretty ? [.prettyPrinted] : [])
    }
    /// Dictionaries and arrays are walked; a number that is NaN or +-Infinity becomes null; booleans stay booleans.
    nonisolated static func sane(_ v: Any) -> Any {
        switch v {
        case let d as [String: Any]: return d.mapValues { sane($0) }
        case let a as [Any]: return a.map { sane($0) }
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n }
            return n.doubleValue.isFinite ? n : NSNull()
        default: return v
        }
    }

    /// Numbers from a request, kept in +-1e9: Int(1e30) or Int(.nan) traps, so one bad body killed the core.
    nonisolated static func finite(_ d: [String: Any]) -> [String: Any] {
        d.mapValues { v in
            if let m = v as? [String: Any] { return finite(m) }
            guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), case let x = n.doubleValue, !(x.isFinite && abs(x) <= 1e9) else { return v }
            return x.isNaN ? 0 : x > 0 ? 1e9 : -1e9
        }
    }
}

/// gzip for the pages: raw DEFLATE from Foundation (its "zlib" is RFC 1951) inside a gzip header and trailer.
enum Gzip {
    nonisolated(unsafe) private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i); for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }; return c }
    static func crc32(_ d: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        d.withUnsafeBytes { (b: UnsafeRawBufferPointer) in for x in b { c = table[Int((c ^ UInt32(x)) & 0xFF)] ^ (c >> 8) } }
        return c ^ 0xFFFFFFFF
    }
    static func gzip(_ d: Data) -> Data? {
        guard let raw = try? (d as NSData).compressed(using: .zlib) as Data else { return nil }
        var out = Data([0x1f, 0x8b, 0x08, 0, 0, 0, 0, 0, 0, 0xff]); out.append(raw)
        var crc = crc32(d).littleEndian, size = UInt32(truncatingIfNeeded: d.count).littleEndian
        withUnsafeBytes(of: &crc) { out.append(contentsOf: $0) }; withUnsafeBytes(of: &size) { out.append(contentsOf: $0) }
        return out
    }
}
