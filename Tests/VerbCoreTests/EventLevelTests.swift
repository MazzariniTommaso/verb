import XCTest
@testable import VerbCore

/// The levels of the event map: L0 silent, L1 passing, L2 to read, L3 to decide, L4 blocking.
/// The overlay keeps a message for as long as its level says.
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
        XCTAssertEqual(EventLevel.allCases.filter(\.heldUnderPointer), [.read, .decide, .blocking])
    }

    func testNothingToSayIsSilent() {
        XCTAssertEqual(level { _ in }, .silent)
    }

    func testSentencesStayLongEnoughToRead() {
        for message in [OverlayFacts.Message.nothingHeard, .notPasted, .hint, .wordOffer, .blocked(.accessibility), .blocked(.secureInput), .blocked(.microphone), .escapeAgain, .stillWriting] {
            XCTAssertEqual(level { $0.message = message }, .read, "\(message)")
        }
    }

    func testAnActionThatWaitsForAnAnswerStays() {
        XCTAssertEqual(level { $0.message = .cancelled }, .decide)
        XCTAssertEqual(level { $0.message = .failed(retry: true) }, .decide)
        XCTAssertEqual(level { $0.message = .noWriter(.notDownloaded, wordsKept: true) }, .decide)
        XCTAssertEqual(level { $0.answer = true }, .decide)
    }

    func testAMessageWithNothingToPressNeverWaitsForever() {
        XCTAssertEqual(level { $0.message = .failed(retry: false) }, .read)
        let all: [OverlayFacts.Message] = [.cancelled, .notPasted, .failed(retry: true), .failed(retry: false), .blocked(.accessibility), .blocked(.secureInput), .blocked(.microphone),
                                           .nothingHeard, .wordOffer, .escapeAgain, .stillWriting, .hint, .noWriter(.off, wordsKept: false)]
        for message in all where message.level == .decide { XCTAssertNotNil(message.action, "\(message)") }
    }

    func testTheBoxOutranksAMessage() {
        XCTAssertEqual(level { $0.answer = true; $0.message = .hint }, .decide)
    }
}
