import XCTest
@testable import TinyTVKidsCore

final class ScheduleCasesTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)

    func testEightSyntheticScheduleCasesFromRegenerableSeed() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "schedule-demo-seed", withExtension: "json"))
        let seed = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let rules = try XCTUnwrap(Schedule.clean(seed["rules"]))
        let cases = try XCTUnwrap(seed["cases"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 8)

        for sample in cases {
            let name = try XCTUnwrap(sample["name"] as? String)
            var parts = DateComponents()
            parts.year = sample["year"] as? Int
            parts.month = sample["month"] as? Int
            parts.day = sample["day"] as? Int
            parts.hour = sample["hour"] as? Int
            parts.minute = sample["minute"] as? Int
            let moment = try XCTUnwrap(calendar.date(from: parts), name)
            let state = Schedule.state(rules: rules, at: moment, used: sample["used"] as? Double ?? 0)
            XCTAssertEqual(state["locked"] as? String, sample["locked"] as? String, name)
            XCTAssertEqual(state["kind"] as? String, sample["kind"] as? String, name)
            XCTAssertEqual(state["warn"] as? String, sample["warn"] as? String ?? "", name)
        }
    }
}
