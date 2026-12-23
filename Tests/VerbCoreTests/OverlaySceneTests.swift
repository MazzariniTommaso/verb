import CoreGraphics
import XCTest
@testable import VerbCore

final class OverlaySceneTests: XCTestCase {
    private func scene(_ change: (inout OverlayFacts) -> Void) -> OverlayScene {
        var facts = OverlayFacts(); change(&facts); return OverlayScene.of(facts)
    }

    func testAtRestNothingShows() {
        XCTAssertTrue(scene { _ in }.isEmpty)
    }

    func testRecordingKeepsWordsOffTheRowAndOpensForThem() {
        // Closed: the dot on the left, the time and Stop on the right, nothing else.
        XCTAssertEqual(scene { $0.activity = .recording }, OverlayScene(lead: .recording, trail: .stop))
        XCTAssertEqual(scene { $0.activity = .recording; $0.words = true }.body, .words(edit: false))
        XCTAssertEqual(scene { $0.activity = .recording; $0.mode = .edit }, OverlayScene(lead: .editing, trail: .stop))
        XCTAssertEqual(scene { $0.activity = .recording; $0.mode = .edit; $0.words = true }, OverlayScene(lead: .editing, trail: .stop, body: .words(edit: true)))
    }

    func testTheLastSecondsOfASilentDictationReplaceTheTime() {
        XCTAssertEqual(scene { $0.activity = .recording; $0.silenceLeft = 3 }, OverlayScene(lead: .recording, trail: .countdown(3)))
        XCTAssertEqual(scene { $0.activity = .recording; $0.silenceLeft = 2; $0.words = true }, OverlayScene(lead: .recording, trail: .countdown(2), body: .words(edit: false)))
    }

    func testASecondEscapeIsAskedForInAMessage() {
        XCTAssertEqual(scene { $0.activity = .recording; $0.message = .escapeAgain }, OverlayScene(lead: .recording, trail: .stop, body: .message(.escapeAgain)))
        XCTAssertEqual(scene { $0.activity = .recording; $0.message = .escapeAgain; $0.silenceLeft = 2; $0.words = true }.body, .message(.escapeAgain))
    }

    func testARecordingShowsThatTheLastDictationIsStillBeingWritten() {
        XCTAssertEqual(scene { $0.activity = .recording; $0.writingBehind = true }, OverlayScene(lead: .recording, trail: .stop, behind: true))
        XCTAssertTrue(scene { $0.activity = .recording; $0.mode = .request; $0.writingBehind = true }.behind)
        XCTAssertFalse(scene { $0.activity = .recording }.behind)
        XCTAssertFalse(scene { $0.activity = .working; $0.writingBehind = true }.behind, "only a recording has one behind it")
        XCTAssertFalse(scene { $0.writingBehind = true }.behind)
    }

    func testWritingIsInkDropsOnTheCapsule() {
        XCTAssertEqual(scene { $0.activity = .working }, OverlayScene(lead: .working))
        XCTAssertEqual(scene { $0.activity = .working; $0.message = .stillWriting }, OverlayScene(lead: .working, body: .message(.stillWriting)))
    }

    func testAMeetingStaysOnTheCapsuleWithItsTime() {
        XCTAssertTrue(OverlayFacts.Meeting.recording.staysInView)
        XCTAssertTrue(OverlayFacts.Meeting.writing.staysInView)
        XCTAssertFalse(OverlayFacts.Meeting.idle.staysInView)
        XCTAssertEqual(scene { $0.meeting = .recording }, OverlayScene(lead: .meeting, trail: .time))
        XCTAssertEqual(scene { $0.meeting = .writing }, OverlayScene(lead: .writingNotes))
        // A dictation during the meeting takes its place, and so does a message.
        XCTAssertEqual(scene { $0.meeting = .recording; $0.activity = .recording }.lead, .recording)
        XCTAssertEqual(scene { $0.meeting = .recording; $0.message = .nothingHeard }.body, .message(.nothingHeard))
    }

    func testARequestOpensTheBoxAsYouSpeak() {
        XCTAssertEqual(scene { $0.activity = .recording; $0.mode = .request }, OverlayScene(lead: .recording, trail: .stop, body: .answer))
        XCTAssertEqual(scene { $0.activity = .working; $0.mode = .request; $0.answer = true }, OverlayScene(lead: .working, trail: .close, body: .answer))
        XCTAssertEqual(scene { $0.answer = true }, OverlayScene(lead: .answer, trail: .close, body: .answer))
    }

    func testAMessageStandsAloneAndOnlyAnActionGivesItAClose() {
        XCTAssertEqual(scene { $0.message = .nothingHeard }, OverlayScene(body: .message(.nothingHeard)))
        XCTAssertEqual(scene { $0.message = .notPasted }, OverlayScene(body: .message(.notPasted)))
        XCTAssertEqual(scene { $0.message = .hint }, OverlayScene(body: .message(.hint)))
        XCTAssertEqual(scene { $0.message = .cancelled }, OverlayScene(trail: .close, body: .message(.cancelled)))
        XCTAssertEqual(scene { $0.message = .failed(retry: true) }, OverlayScene(trail: .close, body: .message(.failed(retry: true))))
        XCTAssertEqual(scene { $0.message = .wordOffer }, OverlayScene(trail: .close, body: .message(.wordOffer)))
    }

    func testEveryMessageHasOneActionAtMost() {
        let all: [OverlayFacts.Message] = [.cancelled, .notPasted, .failed(retry: true), .failed(retry: false), .blocked(.accessibility), .blocked(.secureInput), .blocked(.microphone),
                                           .nothingHeard, .wordOffer, .escapeAgain, .stillWriting, .hint, .noWriter(.off, wordsKept: true)]
        XCTAssertEqual(all.map(\.action), [.restore, nil, .retry, nil, .openSettings, nil, .openSettings, nil, .addWord, nil, nil, nil, .openModels])
    }

    func testABoxOutranksAMessage() {
        XCTAssertEqual(scene { $0.answer = true; $0.message = .hint }.body, .answer)
    }

    func testThereIsNoTickAndNoCopiedMarkNothingToShowWhenTextWentIn() {
        // The text in the field is the confirmation: with no message, nothing is left on show.
        XCTAssertTrue(scene { _ in }.isEmpty)
        XCTAssertNil(scene { _ in }.lead)
    }
}

final class VoiceDotsTests: XCTestCase {
    func testDotsRestSmallAndGrowWithTheVoice() {
        let silent = VoiceDots.heights(level: 0, time: 1)
        XCTAssertEqual(silent.count, VoiceDots.count)
        XCTAssertTrue(silent.allSatisfy { $0 == 5 })
        for time in stride(from: 0.0, to: 3, by: 0.37) {
            let soft = VoiceDots.heights(level: 0.3, time: time), loud = VoiceDots.heights(level: 0.9, time: time)
            for index in 0..<VoiceDots.count {
                XCTAssertLessThanOrEqual(soft[index], loud[index])
                XCTAssertLessThanOrEqual(loud[index], 18)
                XCTAssertGreaterThanOrEqual(soft[index], 5)
            }
        }
        // Levels out of range are held to it.
        XCTAssertEqual(VoiceDots.heights(level: -1, time: 0), VoiceDots.heights(level: 0, time: 0))
        XCTAssertTrue(VoiceDots.heights(level: 5, time: 0).allSatisfy { $0 <= 18 })
    }
}

final class AskKeysTests: XCTestCase {
    func testTheAskKeysComeWithSettingsSavedBeforeThem() throws {
        // Saved before the ask keys existed: the entry is missing, and the other keys are kept.
        var saved = KeyBindings(); saved.voiceEdit = nil
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? [String: Any])
        object["ask"] = nil
        let keys = try JSONDecoder().decode(KeyBindings.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(keys.ask, .optionCommand)
        XCTAssertNil(keys.voiceEdit)
        // Left without keys on purpose, it stays so.
        var none = KeyBindings(); none.ask = nil
        XCTAssertNil(try JSONDecoder().decode(KeyBindings.self, from: JSONEncoder().encode(none)).ask)
        XCTAssertTrue(KeyTarget.ask.hold)
    }

    func testGivingTheAskKeysToAnotherActionTakesThemAway() {
        var keys = KeyBindings(), transforms: [Transform] = []
        KeyBindings.assign(.optionCommand, to: .dictation, keys: &keys, transforms: &transforms)
        XCTAssertEqual(keys.dictation, .optionCommand)
        XCTAssertNil(keys.ask)
        XCTAssertEqual(KeyBindings.owner(of: .optionCommand, keys: keys, transforms: []), .dictation)
    }

    func testAFollowUpCarriesTheLastQuestions() throws {
        let turns = (1...6).map { Assistant.Turn(question: "q\($0)", answer: String(repeating: "a", count: 1000)) }
        let message = Assistant.userMessage(request: "E il Sole?", near: nil, screen: nil, earlier: turns)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(message.utf8)) as? [String: Any])
        let earlier = try XCTUnwrap(payload["earlier"] as? [[String: String]])
        XCTAssertEqual(earlier.map { $0["question"] }, ["q3", "q4", "q5", "q6"])
        XCTAssertEqual(earlier.first?["answer"]?.count, 800)
        XCTAssertNil(try XCTUnwrap(JSONSerialization.jsonObject(with: Data(Assistant.userMessage(request: "x", near: nil, screen: nil).utf8)) as? [String: Any])["earlier"])
        XCTAssertTrue(Assistant.systemPrompt(personal: nil, place: nil, style: nil, hasContext: false, conversation: true).contains("earlier"))
    }
}

/// What stops dictation is said when you press Verb's keys, never over a recording or a box.
final class BlockedSceneTests: XCTestCase {
    private func scene(_ change: (inout OverlayFacts) -> Void) -> OverlayScene {
        var facts = OverlayFacts(); change(&facts); return OverlayScene.of(facts)
    }

    func testABlockedStateIsAMessageWithItsActionExceptSecureInput() {
        for reason in [OverlayFacts.Blocked.accessibility, .microphone] {
            XCTAssertEqual(scene { $0.message = .blocked(reason) }, OverlayScene(trail: .close, body: .message(.blocked(reason))))
            XCTAssertEqual(OverlayFacts.Message.blocked(reason).action, .openSettings)
        }
        XCTAssertEqual(scene { $0.message = .blocked(.secureInput) }, OverlayScene(body: .message(.blocked(.secureInput))))
        XCTAssertNil(OverlayFacts.Message.blocked(.secureInput).action, "the other app has to release it")
    }

    func testNothingBlockedShowsNothing() {
        XCTAssertTrue(scene { _ in }.isEmpty)
    }

    func testARecordingOrWritingIsNeverCovered() {
        XCTAssertEqual(scene { $0.message = .blocked(.microphone); $0.activity = .recording }, OverlayScene(lead: .recording, trail: .stop))
        XCTAssertEqual(scene { $0.message = .blocked(.accessibility); $0.activity = .working }, OverlayScene(lead: .working))
    }

    func testTheLastMinuteOfARecordingShowsTheTimeLeft() {
        XCTAssertEqual(RecordingTime.label(elapsed: 5.9, limit: 1200), "0:05")
        XCTAssertEqual(RecordingTime.label(elapsed: 1139, limit: 1200), "18:59")
        XCTAssertEqual(RecordingTime.label(elapsed: 1140, limit: 1200), "−1:00")
        XCTAssertEqual(RecordingTime.label(elapsed: 1141.5, limit: 1200), "−0:59")
        XCTAssertEqual(RecordingTime.label(elapsed: 1201, limit: 1200), "−0:00")
        XCTAssertFalse(RecordingTime.isLastMinute(elapsed: 1139, limit: 1200))
    }
}
