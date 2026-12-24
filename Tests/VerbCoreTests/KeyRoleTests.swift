import XCTest
@testable import VerbCore

/// Which key does what: fn dictates, ⌃⌥ only edits a selection, ⌥⌘ takes every request.
final class KeyRoleTests: XCTestCase {
    func testTheDictationKeysAlwaysDictate() {
        for selection in [KeyRole.Selection.text, .none, .unknown] {
            XCTAssertEqual(KeyRole.action(for: .dictation, selection: selection), .dictate)
        }
    }

    func testTheEditKeysEditASelection() {
        XCTAssertEqual(KeyRole.action(for: .command, selection: .text), .edit)
        // An app that doesn't show its selection is asked by copying once you have spoken.
        XCTAssertEqual(KeyRole.action(for: .command, selection: .unknown), .edit)
    }

    func testTheEditKeysWithNothingSelectedAskForASelectionAndNeverTakeARequest() {
        XCTAssertEqual(KeyRole.action(for: .command, selection: .none), .selectFirst)
    }

    func testTheEditKeysTakeTheLastDictationOnlyWhileItIsStillWhereItWent() {
        XCTAssertEqual(KeyRole.action(for: .command, selection: .none, lastPaste: .ready), .editLastDictation)
        for verdict in [LastPaste.Verdict.expired, .otherField, .textChanged] {
            XCTAssertEqual(KeyRole.action(for: .command, selection: .none, lastPaste: verdict), .selectFirst, "\(verdict)")
        }
        // A selection always wins, and the other keys never look at the last paste.
        XCTAssertEqual(KeyRole.action(for: .command, selection: .text, lastPaste: .ready), .edit)
        XCTAssertEqual(KeyRole.action(for: .command, selection: .unknown, lastPaste: .ready), .edit)
        XCTAssertEqual(KeyRole.action(for: .ask, selection: .none, lastPaste: .ready), .request)
        XCTAssertEqual(KeyRole.action(for: .dictation, selection: .none, lastPaste: .ready), .dictate)
    }

    func testTheRequestKeysTakeEveryRequestWhateverIsSelected() {
        for selection in [KeyRole.Selection.text, .none, .unknown] {
            XCTAssertEqual(KeyRole.action(for: .ask, selection: selection), .request)
        }
    }

    func testWhatIsSelectedWhereTheKeysWentDown() {
        XCTAssertEqual(KeyRole.selection(text: "some words", cursorOnly: false, canEdit: true), .text)
        XCTAssertEqual(KeyRole.selection(text: "", cursorOnly: true, canEdit: true), .none, "a cursor with nothing selected")
        XCTAssertEqual(KeyRole.selection(text: "", cursorOnly: false, canEdit: true), .unknown, "an app that hides its selection")
        XCTAssertEqual(KeyRole.selection(text: "", cursorOnly: false, canEdit: false), .none, "nowhere to edit")
        XCTAssertEqual(KeyRole.selection(text: "some words", cursorOnly: false, canEdit: false), .text, "a selection is read even where Verb can't write")
    }
}

/// Whether the last paste can still be edited: recent, in the same field, and
/// exactly what the field holds before the cursor.
final class LastPasteTests: XCTestCase {
    func testTheDictationIsSelectedOnlyAsTheEditGoesInAndOtherwiseLetGo() {
        XCTAssertTrue(LastPaste.maySelect(.ready, keysHeld: false))
        XCTAssertFalse(LastPaste.maySelect(.ready, keysHeld: true))
        for verdict in [LastPaste.Verdict.expired, .otherField, .textChanged] { XCTAssertFalse(LastPaste.maySelect(verdict, keysHeld: false)) }
        XCTAssertTrue(LastPaste.putsCursorBack(selected: true, pasteSent: false))
        XCTAssertFalse(LastPaste.putsCursorBack(selected: true, pasteSent: true))
        XCTAssertFalse(LastPaste.putsCursorBack(selected: false, pasteSent: false), "nothing was selected")
    }

    private let text = "Ciao Marco, ci vediamo domani."

    func testAPasteIsReadyWhileItIsRecentInTheSameFieldAndStillBeforeTheCursor() {
        XCTAssertEqual(LastPaste.verdict(pasted: text, age: 5, window: LastPaste.editWindow, sameField: true, before: text), .ready)
        XCTAssertEqual(LastPaste.verdict(pasted: text, age: 30, window: LastPaste.editWindow, sameField: true, before: text), .ready, "The edge counts")
        XCTAssertEqual(LastPaste.verdict(pasted: text, age: 30.1, window: LastPaste.editWindow, sameField: true, before: text), .expired)
    }

    func testEditingGetsHalfAMinute() {
        XCTAssertEqual(LastPaste.editWindow, 30)
        XCTAssertEqual(LastPaste.verdict(pasted: text, age: 45, window: LastPaste.editWindow, sameField: true, before: text), .expired)
    }

    func testAnotherFieldOrChangedTextIsNotThePaste() {
        XCTAssertEqual(LastPaste.verdict(pasted: text, age: 5, window: 60, sameField: false, before: text), .otherField)
        XCTAssertEqual(LastPaste.verdict(pasted: text, age: 5, window: 60, sameField: true, before: "Ciao Marco, ci vediamo dopodomani."), .textChanged)
        XCTAssertEqual(LastPaste.verdict(pasted: text, age: 5, window: 60, sameField: true, before: text + " Ok"), .textChanged, "Typing after it moves the cursor off")
        XCTAssertEqual(LastPaste.verdict(pasted: text, age: 5, window: 60, sameField: true, before: nil), .textChanged, "A field that can't say is not trusted")
    }

    func testNothingPastedIsExpiredAndTheFieldIsOnlyReadWhenItMatters() {
        XCTAssertEqual(LastPaste.verdict(pasted: nil, age: 1, window: 60, sameField: true, before: "x"), .expired)
        XCTAssertEqual(LastPaste.verdict(pasted: "", age: 1, window: 60, sameField: true, before: ""), .expired)
        XCTAssertEqual(LastPaste.verdict(pasted: text, age: -1, window: 60, sameField: true, before: text), .expired, "A clock that went back")
        var reads = 0
        func read() -> String? { reads += 1; return text }
        _ = LastPaste.verdict(pasted: text, age: 90, window: 60, sameField: true, before: read())
        _ = LastPaste.verdict(pasted: text, age: 5, window: 60, sameField: false, before: read())
        XCTAssertEqual(reads, 0)
        XCTAssertEqual(LastPaste.verdict(pasted: text, age: 5, window: 60, sameField: true, before: read()), .ready); XCTAssertEqual(reads, 1)
    }

    func testTheLengthIsInUTF16UnitsAsAccessibilityCountsThem() {
        XCTAssertEqual(LastPaste.length(of: "è ok"), 4)
        XCTAssertEqual(LastPaste.length(of: "ok 👍"), 5, "An emoji is two units")
    }

    func testSettingsWithKeysForAnActionVerbDoesNotHaveStillOpen() throws {
        let saved = #"{"dictation":{"label":"fn","modifiers":16},"undoLast":{"label":"⌃ ⌘ Z","modifiers":9,"keyCode":6},"notepad":null}"#
        let keys = try JSONDecoder().decode(KeyBindings.self, from: Data(saved.utf8))
        XCTAssertEqual(keys.dictation, .fn)
        XCTAssertNil(keys.notepad, "No keys on purpose is remembered")
        XCTAssertEqual(keys.pasteLast, .controlCommandV)
    }

    func testReturnOnTheAnswerBoxDoesWhatItsMainButtonSays() {
        XCTAssertEqual(AnswerReturn.of(files: false, text: true, canInsert: true), .insert)
        XCTAssertEqual(AnswerReturn.of(files: false, text: true, canInsert: false), .copy)
        XCTAssertEqual(AnswerReturn.of(files: true, text: false, canInsert: false), .openFile)
        XCTAssertEqual(AnswerReturn.of(files: false, text: false, canInsert: true), .close, "nothing to use: the box only closes")
    }
}
