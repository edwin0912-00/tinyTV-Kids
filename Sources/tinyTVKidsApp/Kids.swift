// App-local paths and loopback API configuration.
import Foundation

enum Kids {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    /// App-local history and folder configuration.
    static let support = home.appendingPathComponent("Library/Application Support/tinyTV-Kids")
    static let cache = home.appendingPathComponent("Library/Caches/tinyTV-Kids")

    /// The chooser and the API: 127.0.0.1 only. 8991 first; the next free one up to 8999 when something else holds it.
    nonisolated(unsafe) static var apiPort: UInt16 = 8991

    static func log(_ s: String) {
        NSLog("tinyTV Kids: %@", s)
    }

    // MARK: config.json (additional local media folders)

    static var configURL: URL { support.appendingPathComponent("config.json") }

    static func readConfig() -> [String: Any] {
        (try? Data(contentsOf: configURL)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    static func writeConfig(_ c: [String: Any]) {
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        if let d = PhoneServer.jsonData(c, pretty: true) { try? d.write(to: configURL, options: .atomic) }
    }
}
