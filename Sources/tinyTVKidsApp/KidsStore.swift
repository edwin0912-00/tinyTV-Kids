import Foundation

/// Local playback history and bookmarks, saved only in the app's own support folder.
@MainActor
final class KidsStore {
    private let url = Kids.support.appendingPathComponent("kino.json")
    private var data: [String: Any]
    init() { data = (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:] }

    var history: [[String: Any]] { get { data["history"] as? [[String: Any]] ?? [] } set { data["history"] = newValue } }
    var fav: [[String: Any]] { get { data["fav"] as? [[String: Any]] ?? [] } set { data["fav"] = newValue } }
    private func save() {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let bytes = PhoneServer.jsonData(data) { try? bytes.write(to: url, options: .atomic) }
    }
    func home() -> [String: Any] { ["history": history, "fav": fav] }
    func progress(_ id: String) -> [String: Any]? { history.first { $0["id"] as? String == id } }
    func bookmark(_ entry: [String: Any], on: Bool) {
        guard let id = entry["id"] as? String else { return }
        fav.removeAll { $0["id"] as? String == id }
        if on { fav.insert(["id": id, "title": entry["title"] ?? "", "at": Date().timeIntervalSince1970], at: 0) }
        save()
    }
    func forget(_ id: String) { history.removeAll { $0["id"] as? String == id }; save() }
    func recordStart(_ item: LocalLibrary.Item, from: Double) {
        let id = "file:" + item.id
        var entry = progress(id) ?? ["id": id, "title": item.title, "poster": "/thumb/\(item.id).jpg"]
        entry["position"] = max(from, 0); entry["updated"] = Date().timeIntervalSince1970
        history.removeAll { $0["id"] as? String == id }
        history.insert(entry, at: 0); history = Array(history.prefix(60)); save()
    }
    func saveProgress(_ id: String, position: Double, duration: Double) {
        guard let index = history.firstIndex(where: { $0["id"] as? String == id }) else { return }
        var entry = history[index]
        entry["position"] = max(position, 0); if duration > 0 { entry["duration"] = duration }
        entry["updated"] = Date().timeIntervalSince1970; history[index] = entry; save()
    }
}
