import XCTest
@testable import VerbCore

/// Home shows one tip at a time: a hint never takes the place of what is on show, and the guided
/// first message outranks a hint.
final class HomeTipTests: XCTestCase {
    private let first = HomeTip.firstMessage(app: "Messages", bundleID: "com.apple.MobileSMS")

    func testWithNothingOnShowTheTipShows() {
        for tip in [HomeTip.otherKeys, .sayIt, first] { XCTAssertEqual(HomeTip.shown(tip, over: nil), tip) }
    }

    func testAHintNeverReplacesATip() {
        XCTAssertEqual(HomeTip.shown(.sayIt, over: .otherKeys), .otherKeys)
        XCTAssertEqual(HomeTip.shown(.otherKeys, over: .sayIt), .sayIt)
        XCTAssertEqual(HomeTip.shown(.otherKeys, over: first), first)
        XCTAssertEqual(HomeTip.shown(.sayIt, over: .firstMessageDone), .firstMessageDone)
    }

    func testTheFirstMessageOutranksAHint() {
        XCTAssertEqual(HomeTip.shown(first, over: .otherKeys), first)
        XCTAssertEqual(HomeTip.shown(first, over: .sayIt), first)
    }

    func testAnotherAppReplacesTheOneChosenAndItsEndReplacesIt() {
        let other = HomeTip.firstMessage(app: "Slack", bundleID: "com.tinyspeck.slackmacgap")
        XCTAssertEqual(HomeTip.shown(other, over: first), other)
        XCTAssertEqual(HomeTip.shown(.firstMessageDone, over: first), .firstMessageDone)
        XCTAssertEqual(HomeTip.shown(.firstMessageDone, over: .otherKeys), .otherKeys, "it ends nothing that is not on show")
    }
}
