import Foundation

/// Local viewing-window rules and playback accounting. No remote sync or device gate.
public final class Schedule: @unchecked Sendable {
    public static let shared = Schedule()
    public static let defaults: [String: Any] = [
        "weekday": ["limit": 0, "sleep": "21:00", "wake": "07:00"],
        "weekend": ["limit": 0, "sleep": "22:00", "wake": "08:00"]
    ]

    private let lock = NSLock()
    private let support = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/tinyTV-Kids", isDirectory: true)
    private var rules = Schedule.defaults
    private var dayKey = ""
    private var usedSeconds = 0.0
    private var positions: [String: Double] = [:]

    public init() {
        let url = support.appendingPathComponent("schedule.json")
        if let data = try? Data(contentsOf: url),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let clean = Self.clean(json["rules"]) { rules = clean }
        if let data = try? Data(contentsOf: url),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            dayKey = json["day"] as? String ?? ""
            usedSeconds = json["usedSeconds"] as? Double ?? 0
        }
        resetUsageIfNeeded(Date())
    }

    public static func minutes(_ value: Any?) -> Int? {
        guard let text = value as? String,
              text.range(of: #"^([01]\d|2[0-3]):[0-5]\d$"#, options: .regularExpression) != nil else { return nil }
        return Int(text.prefix(2))! * 60 + Int(text.suffix(2))!
    }

    public static func clean(_ value: Any?) -> [String: Any]? {
        guard let input = value as? [String: Any] else { return nil }
        var result: [String: Any] = [:]
        for kind in ["weekday", "weekend"] {
            guard let rule = input[kind] as? [String: Any] else { return nil }
            let raw = (rule["limit"] as? NSNumber)?.doubleValue ?? 0
            let limit = raw.isFinite ? Int(min(max(raw, 0), 1440)) : 0
            let sleep = minutes(rule["sleep"]), wake = minutes(rule["wake"])
            let enabled = sleep != nil && wake != nil && sleep != wake
            result[kind] = ["limit": limit, "sleep": enabled ? rule["sleep"] as! String : "", "wake": enabled ? rule["wake"] as! String : ""]
        }
        return result
    }

    private static func day(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }
    public static func isWeekend(_ date: Date) -> Bool {
        let weekday = Calendar.current.component(.weekday, from: date)
        return weekday == 1 || weekday == 7
    }
    private static func hhmm(_ value: Int) -> String { String(format: "%02d:%02d", (value / 60) % 24, value % 60) }
    private static func duration(_ value: Int) -> String { value >= 60 ? "\(value / 60) hr \(value % 60 > 0 ? "\(value % 60) min" : "")" : "\(value) min" }

    public static func state(rules: [String: Any], at now: Date, used: Double) -> [String: Any] {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        func rule(_ date: Date) -> [String: Any] { rules[isWeekend(date) ? "weekend" : "weekday"] as? [String: Any] ?? [:] }
        let today = rule(now), next = rule(tomorrow)
        let minute = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        let limit = today["limit"] as? Int ?? 0, usedMinutes = Int(used.rounded(.down))
        var result: [String: Any] = ["kind": isWeekend(now) ? "weekend" : "weekday", "limit": limit, "used": usedMinutes,
                                     "left": limit > 0 ? max(limit - usedMinutes, 0) : -1,
                                     "locked": "", "title": "", "text": "", "warn": "", "rules": rules]
        let wakeToday = minutes(today["wake"])
        let eveningRules = (minutes(next["sleep"]) ?? 0) >= 720 ? next : today
        let sleepEvening = minutes(eveningRules["sleep"]).flatMap { $0 >= 720 ? $0 : nil }
        let sleepMorning = minutes(today["sleep"]).flatMap { $0 < 720 ? $0 : nil }
        var asleep = false, until = ""
        if let wake = wakeToday, minute < wake, sleepMorning.map({ minute >= $0 }) ?? true { asleep = true; until = hhmm(wake) }
        if !asleep, let sleep = sleepEvening, minute >= sleep { asleep = true; until = next["wake"] as? String ?? "" }
        if asleep {
            result["locked"] = "sleep"; result["title"] = "Час спати"
            result["text"] = until.isEmpty ? "Фільми повернуться вранці" : "Фільми повернуться о \(until)"
            return result
        }
        if limit > 0, usedMinutes >= limit {
            let nextLimit = next["limit"] as? Int ?? 0
            result["locked"] = "limit"; result["title"] = "На сьогодні все"
            result["text"] = nextLimit > 0 ? "Завтра буде ще \(duration(nextLimit))" : "Завтра можна знову"
            return result
        }
        if limit > 0, limit - usedMinutes <= 5 { result["warn"] = "Ще \(max(limit - usedMinutes, 1)) хв на сьогодні" }
        else if let sleep = sleepEvening, sleep - minute <= 10, sleep - minute > 0 { result["warn"] = "Скоро час спати: о \(hhmm(sleep))" }
        return result
    }

    private func resetUsageIfNeeded(_ now: Date) {
        let key = Self.day(now)
        if key != dayKey { dayKey = key; usedSeconds = 0; positions.removeAll() }
    }

    /// Call when local playback opens and on each progress save. Seeks are excluded from watched time.
    public func recordProgress(id: String, position: Double, at now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        resetUsageIfNeeded(now)
        if let previous = positions[id] {
            let delta = position - previous
            if delta > 0 && delta <= 30 { usedSeconds += delta }
        }
        positions[id] = position
        persist()
    }

    public func apply(_ value: Any?) {
        guard let clean = Self.clean(value) else { return }
        lock.lock(); defer { lock.unlock() }
        rules = clean
        persist()
    }

    public func state(at now: Date = Date(), used: Double? = nil) -> [String: Any] {
        lock.lock(); defer { lock.unlock() }
        resetUsageIfNeeded(now)
        return Self.state(rules: rules, at: now, used: used ?? usedSeconds / 60)
    }

    public func refusal() -> [String: Any]? {
        let value = state()
        guard let reason = value["locked"] as? String, !reason.isEmpty else { return nil }
        return ["error": "\(value["title"] ?? ""). \(value["text"] ?? "")", "locked": reason]
    }

    public func save() { lock.lock(); defer { lock.unlock() }; persist() }

    private func persist() {
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let object: [String: Any] = ["rules": rules, "day": dayKey, "usedSeconds": usedSeconds]
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) {
            try? data.write(to: support.appendingPathComponent("schedule.json"), options: .atomic)
        }
    }
}
