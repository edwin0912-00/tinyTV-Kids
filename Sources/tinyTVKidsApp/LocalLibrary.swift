// tinyTV Kids local media library. Videos in ~/Movies/tinyTV-Kids and in any folder the user selected are listed in «Моя бібліотека» and play in the same
// full-window player as the films. Files are served to the window by the core with Range support (seeking works), covers are
// frames taken from the video itself. WebKit plays mp4 / m4v / mov (H.264, HEVC) and, on macOS 13.3+, webm; mkv, avi and
// the like need a converter this app does not carry, so they are counted but not listed.
// Files stay in their selected folders; the app makes no copies and sends nothing away.
import AppKit
import AVFoundation
import CryptoKit

final class LocalLibrary: @unchecked Sendable {
    static let shared = LocalLibrary()
    static let playable: Set<String> = ["mp4", "m4v", "mov", "webm"]
    static let unsupported: Set<String> = ["mkv", "avi", "wmv", "flv", "mpg", "mpeg", "ts", "m2ts", "divx", "vob", "rmvb"]

    struct Item { let id: String, path: String, title: String, size: Int64, mtime: Double, ext: String }

    private let lock = NSLock()
    private var byID: [String: Item] = [:]
    private var scanned = Date.distantPast
    private var lastList: [Item] = [], lastUnsupported = 0

    /// The app's own Movies folder: parents drop files here.
    static var defaultFolder: URL { Kids.home.appendingPathComponent("Movies/tinyTV-Kids") }

    /// Default folder plus the folders in config.json ("library": ["/path", ...]).
    var folders: [URL] {
        var out = [Self.defaultFolder]
        for p in (Kids.readConfig()["library"] as? [String]) ?? [] where !p.isEmpty {
            let u = URL(fileURLWithPath: p)
            if !out.contains(where: { $0.path == u.path }) { out.append(u) }
        }
        return out
    }

    func ensureDefaultFolder() { try? FileManager.default.createDirectory(at: Self.defaultFolder, withIntermediateDirectories: true) }

    func addFolder(_ u: URL) {
        var cfg = Kids.readConfig()
        var l = (cfg["library"] as? [String]) ?? []
        if !l.contains(u.path), u.path != Self.defaultFolder.path { l.append(u.path) }
        cfg["library"] = l; Kids.writeConfig(cfg)
        lock.lock(); scanned = .distantPast; lock.unlock()
    }

    func removeFolder(_ path: String) {
        var cfg = Kids.readConfig()
        cfg["library"] = ((cfg["library"] as? [String]) ?? []).filter { $0 != path }; Kids.writeConfig(cfg)
        lock.lock(); scanned = .distantPast; lock.unlock()
    }

    static func id(for path: String) -> String {
        SHA256.hash(data: Data(path.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    /// Strip common release tags while keeping a readable local filename.
    static func pretty(_ name: String) -> String {
        var s = (name as NSString).deletingPathExtension.replacingOccurrences(of: #"[._]+"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s*\b(2160p|1080p|1080i|720p|480p|4k|uhd|web ?dl|webrip|bluray|blu ray|bdrip|brrip|hdrip|dvdrip|hdtv|x264|x265|h ?264|h ?265|hevc|avc)\b.*$"#, with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"\s*[\[(][^\])]*[\])]\s*$"#, with: "", options: .regularExpression)
        s = s.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "-")))
        return s.isEmpty ? name : s
    }

    /// Walks the folders (3 levels). Kept for 4 s: the page asks once per visit.
    func scan(force: Bool = false) -> (items: [Item], unsupported: Int) {
        lock.lock()
        if !force, Date().timeIntervalSince(scanned) < 4 { let r = (lastList, lastUnsupported); lock.unlock(); return r }
        lock.unlock()
        var items: [Item] = [], unsupported = 0, seen = Set<String>()
        for root in folders {
            guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
                                                         options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let u as URL in e {
                if e.level > 3 { e.skipDescendants(); continue }
                let ext = u.pathExtension.lowercased()
                guard Self.playable.contains(ext) || Self.unsupported.contains(ext),
                      let v = try? u.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]), v.isRegularFile == true else { continue }
                guard seen.insert(u.path).inserted else { continue }
                if Self.unsupported.contains(ext) { unsupported += 1; continue }
                items.append(Item(id: Self.id(for: u.path), path: u.path, title: Self.pretty(u.lastPathComponent), size: Int64(v.fileSize ?? 0),
                                  mtime: v.contentModificationDate?.timeIntervalSince1970 ?? 0, ext: ext))
            }
        }
        items.sort { $0.mtime > $1.mtime }
        lock.lock(); byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }); lastList = items; lastUnsupported = unsupported; scanned = Date(); lock.unlock()
        return (items, unsupported)
    }

    func item(_ id: String) -> Item? {
        lock.lock(); let known = byID[id]; lock.unlock()
        if let known { return known }
        _ = scan(force: true)       // a file added a moment ago
        lock.lock(); defer { lock.unlock() }
        return byID[id]
    }

    /// For the page: {items: [{id, title, size, ext}], folders: [...], unsupported: n}.
    func list() -> [String: Any] {
        let r = scan(force: true)
        let items = r.items.map { ["id": $0.id, "title": $0.title, "mb": Int($0.size / 1_000_000), "ext": $0.ext, "at": $0.mtime] as [String: Any] }
        return ["items": items, "unsupported": r.unsupported, "folders": folders.map { $0.path }, "default": Self.defaultFolder.path]
    }

    // MARK: covers

    private var thumbDir: URL {
        let d = Kids.cache.appendingPathComponent("thumbs")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// A JPEG frame of the video (10 % in, at most 2 min in), kept in the cache. nil when AVFoundation cannot read the file.
    func thumb(_ id: String) async -> Data? {
        guard let it = item(id) else { return nil }
        let f = thumbDir.appendingPathComponent("\(id)-\(Int(it.mtime)).jpg")
        if let d = try? Data(contentsOf: f) { return d }
        let asset = AVURLAsset(url: URL(fileURLWithPath: it.path))
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 800, height: 800)
        let dur = (try? await asset.load(.duration).seconds) ?? 0
        let at = CMTime(seconds: max(0.5, min((dur.isFinite ? dur : 0) * 0.1, 120)), preferredTimescale: 600)
        guard let img = try? await gen.image(at: at).image,
              let jpg = NSBitmapImageRep(cgImage: img).representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { return nil }
        try? jpg.write(to: f, options: .atomic)
        return jpg
    }
}
