import Foundation
import TinyTVKidsCore

/// Local library API used by the original chooser and HTML5 player.
@MainActor
final class Kino {
    static let shared = Kino()
    let store = KidsStore()

    func warmUp() {
        _ = Schedule.shared
        LocalLibrary.shared.ensureDefaultFolder()
    }

    func handle(_ command: String, _ body: [String: Any]) async -> Any {
        switch command {
        case "kino/home": return store.home()
        case "kino/library": return LocalLibrary.shared.list()
        case "kino/localstart":
            guard let id = body["id"] as? String, let item = LocalLibrary.shared.item(id) else { return ["error": "Файл не знайдено"] }
            if let refusal = Schedule.shared.refusal() { return refusal }
            let from = body["from"] as? Double ?? 0
            store.recordStart(item, from: from)
            Schedule.shared.recordProgress(id: "file:" + id, position: from)
            return ["ok": true]
        case "kino/progress":
            guard let id = body["id"] as? String else { return ["error": "Немає id"] }
            let position = body["position"] as? Double ?? 0
            let duration = body["duration"] as? Double ?? 0
            store.saveProgress(id, position: position, duration: duration)
            Schedule.shared.recordProgress(id: id, position: position)
            return ["ok": true]
        case "kino/bookmark":
            store.bookmark(body, on: body["on"] as? Bool ?? true)
            return store.home()
        case "kino/forget":
            store.forget(body["id"] as? String ?? "")
            return store.home()
        case "kino/clock": return Schedule.shared.state()
        case "kino/schedule":
            Schedule.shared.apply(body["rules"])
            return Schedule.shared.state()
        default: return ["error": "Цього немає в локальній бібліотеці"]
        }
    }
}
