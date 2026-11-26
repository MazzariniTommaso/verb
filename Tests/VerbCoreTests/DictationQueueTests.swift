import XCTest
@testable import VerbCore

/// Dictations said while the one before is still being written: one runs at a time, in the order
/// they arrived, and none is dropped without being told so.
final class DictationQueueTests: XCTestCase {
    func testTheFirstRunsAtOnceAndTheRestWait() {
        var queue = DictationQueue<Int>()
        XCTAssertEqual(queue.submit(1), .runs)
        XCTAssertEqual(queue.submit(2), .waits)
        XCTAssertEqual(queue.submit(3), .waits)
        XCTAssertEqual(queue.running, 1)
        XCTAssertEqual(queue.waiting, [2, 3])
    }

    func testTheyRunInArrivalOrderOneAtATime() {
        var queue = DictationQueue<Int>()
        for id in 1...3 { _ = queue.submit(id) }
        XCTAssertEqual(queue.finish(1), 2)
        XCTAssertEqual(queue.running, 2)
        XCTAssertEqual(queue.finish(2), 3)
        XCTAssertNil(queue.finish(3))
        XCTAssertNil(queue.running)
        XCTAssertEqual(queue.submit(4), .runs, "an empty queue runs the next at once")
    }

    func testAtMostThreeWaitBehindTheRunningOne() {
        var queue = DictationQueue<Int>()
        for id in 1...4 { XCTAssertTrue(queue.hasRoom); _ = queue.submit(id) }
        XCTAssertFalse(queue.hasRoom)
        XCTAssertEqual(queue.submit(5), .refused)
        XCTAssertEqual(queue.waiting, [2, 3, 4])
        _ = queue.finish(1)
        XCTAssertTrue(queue.hasRoom)
    }

    func testACancelledWaitingOneIsSkipped() {
        var queue = DictationQueue<Int>()
        for id in 1...3 { _ = queue.submit(id) }
        queue.cancel(2)
        XCTAssertEqual(queue.finish(1), 3)
    }

    func testCancellingTheRunningOneLeavesItToFinish() {
        var queue = DictationQueue<Int>()
        for id in 1...2 { _ = queue.submit(id) }
        queue.cancel(1)
        XCTAssertEqual(queue.running, 1)
        XCTAssertEqual(queue.finish(1), 2)
    }

    func testAnEndThatIsNotTheRunningOneChangesNothing() {
        var queue = DictationQueue<Int>()
        for id in 1...2 { _ = queue.submit(id) }
        XCTAssertNil(queue.finish(2))
        XCTAssertEqual(queue.running, 1)
        XCTAssertEqual(queue.waiting, [2])
    }
}

/// A paste waits for the keys of the next dictation instead of giving up on them.
final class PasteWaitTests: XCTestCase {
    func testWithNoKeysDownItGoesAtOnce() {
        var wait = PasteWait()
        XCTAssertEqual(wait.step(keysDown: false, recording: false, elapsed: 0.02), .go)
        XCTAssertEqual(wait.step(keysDown: false, recording: true, elapsed: 0.02), .go, "a hands-free recording holds no keys")
    }

    func testKeysHeldForARecordingAreWaitedForAsLongAsItLasts() {
        var wait = PasteWait()
        for _ in 0..<2000 { XCTAssertEqual(wait.step(keysDown: true, recording: true, elapsed: 0.02), .wait) }
    }

    func testKeysStuckWithNothingRecordingGiveUpAfterTheLimit() {
        var wait = PasteWait()
        var decision = PasteWait.Decision.wait
        var spent = 0.0
        while decision == .wait && spent < 20 { decision = wait.step(keysDown: true, recording: false, elapsed: 0.5); spent += 0.5 }
        XCTAssertEqual(decision, .giveUp)
        XCTAssertEqual(spent, wait.limit, accuracy: 0.5)
    }

    func testTheLimitStartsOnlyOnceTheRecordingHasEnded() {
        var wait = PasteWait()
        _ = wait.step(keysDown: true, recording: false, elapsed: 7)
        XCTAssertEqual(wait.step(keysDown: true, recording: true, elapsed: 30), .wait)
        XCTAssertEqual(wait.step(keysDown: true, recording: false, elapsed: 7), .wait, "the earlier seconds don't count")
    }
}
