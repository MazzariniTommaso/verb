import XCTest
@testable import VerbCore

/// The levels of the event map in the redesign plan: L0 silent, L1 passing, L2 to read,
/// L3 to decide, L4 blocking. Each case names the events it stands for.
final class EventLevelTests: XCTestCase {
    private func level(_ change: (inout OverlayFacts) -> Void) -> EventLevel {
        var facts = OverlayFacts(); change(&facts); return EventLevel.of(facts)
    }

    func testEachLevelHasItsRules() {
        XCTAssertEqual(EventLevel.silent.seconds, 0.8)
        XCTAssertEqual(EventLevel.passing.seconds, 2)
        XCTAssertEqual(EventLevel.read.seconds, 6)
        XCTAssertNil(EventLevel.decide.seconds, "stays until answered, or no longer on offer")
        XCTAssertNil(EventLevel.blocking.seconds)
        XCTAssertEqual(EventLevel.allCases.filter(\.keptInActivity), [.read, .decide, .blocking])
        XCTAssertEqual(EventLevel.allCases.filter(\.notifies), [.blocking])
        XCTAssertEqual(EventLevel.allCases.filter(\.heldUnderPointer), [.read, .decide, .blocking])
    }

    func testTextThatWentInIsSilent() {
        XCTAssertEqual(level { $0.ending = .delivered }, .silent)           // E59, E60
        XCTAssertEqual(level { _ in }, .silent)                             // nothing going on
    }

    func testShortConfirmationsPass() {
        XCTAssertEqual(level { $0.ending = .asSaid }, .passing)             // E52
        XCTAssertEqual(level { $0.ending = .copied }, .passing)             // E82, E85
        XCTAssertEqual(level { $0.ending = .pasted }, .passing)             // E83
        XCTAssertEqual(level { $0.ending = .learned }, .passing)            // E107
        XCTAssertEqual(level { $0.ending = .cancelled }, .passing)          // E81
    }

    func testSentencesStayLongEnoughToRead() {
        XCTAssertEqual(level { $0.ending = .empty }, .read)                 // E44, E47
        XCTAssertEqual(level { $0.ending = .hint }, .read)                  // E10, E88
        XCTAssertEqual(level { $0.prompt = .suggestion }, .read)            // E106: its Add button needs time
        // shortcut: no buttons on this message yet, so it can't wait for an answer (L3); phase 3 adds them.
        XCTAssertEqual(level { $0.ending = .notPasted }, .read)             // E63–E66, E71
    }

    func testChoicesWaitForAnAnswer() {
        XCTAssertEqual(level { $0.ending = .cancelled; $0.restorable = true }, .decide)  // E78
        XCTAssertEqual(level { $0.ending = .failed }, .decide)              // E75, E76
        XCTAssertEqual(level { $0.paste = true; $0.ending = .notPasted }, .decide)       // E62
        XCTAssertEqual(level { $0.answer = true }, .decide)                 // E97, E100
        XCTAssertEqual(level { $0.prompt = .meetingOffer }, .decide)        // E115
        XCTAssertEqual(level { $0.prompt = .callEnded }, .decide)           // E120
        XCTAssertEqual(level { $0.prompt = .coach }, .decide)               // E109, E110
    }

    func testABoxOrAChoiceOutranksTheEndingBehindIt() {
        XCTAssertEqual(level { $0.ending = .delivered; $0.answer = true }, .decide)
        XCTAssertEqual(level { $0.ending = .copied; $0.prompt = .suggestion }, .read)
    }
}
