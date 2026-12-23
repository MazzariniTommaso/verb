import XCTest
@testable import VerbCore

/// The Activity log keeps what a passing overlay could not say: sentences to read and choices.
final class ActivityTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testNewestFirst() {
        var log = ActivityLog()
        log.add("First", level: .read, at: now)
        log.add("Second", level: .decide, at: now.addingTimeInterval(5))
        XCTAssertEqual(log.entries.map(\.message), ["Second", "First"])
    }

    func testOnlyWhatTheLevelKeepsIsKept() {
        var log = ActivityLog()
        for level in EventLevel.allCases { log.add(level.rawValue.description, level: level, at: now) }
        XCTAssertEqual(Set(log.entries.map(\.level)), Set(EventLevel.allCases.filter(\.keptInActivity)))
    }

    func testItKeepsTheDictationItIsAbout() {
        var log = ActivityLog()
        let id = UUID()
        log.add("Couldn’t finish dictation", level: .decide, dictation: id, at: now)
        XCTAssertEqual(log.entries.first?.dictation, id)
    }

    func testAtMostTwoHundredEntries() {
        var log = ActivityLog()
        for index in 0..<(ActivityLog.capacity + 25) { log.add("Entry \(index)", level: .read, at: now.addingTimeInterval(Double(index))) }
        XCTAssertEqual(log.entries.count, ActivityLog.capacity)
        XCTAssertEqual(log.entries.first?.message, "Entry \(ActivityLog.capacity + 24)", "the oldest go, not the newest")
    }

    func testEntriesOlderThanThirtyDaysGo() {
        var log = ActivityLog()
        log.add("Old", level: .read, at: now)
        log.add("Recent", level: .read, at: now.addingTimeInterval(29 * 86400))
        XCTAssertEqual(log.entries.count, 2)
        log.add("New", level: .read, at: now.addingTimeInterval(31 * 86400))
        XCTAssertEqual(log.entries.map(\.message), ["New", "Recent"])
    }

    func testItSurvivesTheFile() throws {
        var log = ActivityLog()
        log.add("Keys off: Accessibility isn’t allowed", level: .blocking, at: now)
        let back = try JSONDecoder().decode(ActivityLog.self, from: JSONEncoder().encode(log))
        XCTAssertEqual(back, log)
    }

    func testNoDictatedWordIsKept() {
        var log = ActivityLog()
        for said in ["“Composio” is in the dictionary.", "“Composio” was already in the dictionary.", "No file matches “preventivo Rossi”.", "Searching the web for “my doctor”", "Files found: 3"] {
            log.add(said, level: .read)
        }
        XCTAssertEqual(log.entries.map(\.message), ["Files found: 3", "Searching the web", "No file matches the search.", "That word was already in the dictionary.", "A word went into the dictionary."])
    }
}
