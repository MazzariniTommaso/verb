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

/// Whether the last paste can still be edited or taken back: recent, in the same field, and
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

    func testAnUndoTheAppIgnoredIsNotReportedAsDone() {
        func undone(_ pasted: String, _ back: String, _ field: String) -> Bool {
            func first(_ length: Int) -> String? { field.utf16.count >= length ? String(decoding: field.utf16.prefix(length), as: UTF16.self) : nil }
            return LastPaste.isUndone(pasted: pasted, back: back, overBack: back.isEmpty ? "" : first(back.utf16.count), overPaste: first(pasted.utf16.count))
        }
        XCTAssertTrue(undone("hello world", "hello", "hello"))
        XCTAssertFalse(undone("hello world", "hello", "hello world"), "ignored, though the field begins with the old text")
        XCTAssertTrue(undone("hello", "hello world", "hello world"))
        XCTAssertFalse(undone("hello", "hello world", "hello"))
        XCTAssertTrue(undone("hello", "", ""))
        XCTAssertFalse(undone("hello", "", "hello"))
        XCTAssertTrue(undone("Hi.", "ciao", "ciao"))
        XCTAssertFalse(undone("Hi.", "ciao", "Hi."))
    }

    func testUndoPutsBackWhatThePasteReplaced() {
        typealias Replaced = LastPaste.Replaced
        XCTAssertEqual(Replaced.seen(selectionLength: 0, selected: nil, copied: nil), .nothing)
        XCTAssertEqual(Replaced.seen(selectionLength: 0, selected: "", copied: nil), .nothing)
        XCTAssertEqual(Replaced.seen(selectionLength: 5, selected: "hello", copied: nil), .text("hello"))
        XCTAssertEqual(Replaced.seen(selectionLength: 5, selected: nil, copied: nil), .unknown)
        XCTAssertEqual(Replaced.seen(selectionLength: 5, selected: "", copied: nil), .unknown)
        XCTAssertEqual(Replaced.seen(selectionLength: nil, selected: nil, copied: nil), .unknown)
        XCTAssertEqual(Replaced.seen(selectionLength: nil, selected: nil, copied: "hidden"), .text("hidden"))
        XCTAssertEqual(LastPaste.restored(after: .nothing), "")
        XCTAssertEqual(LastPaste.restored(after: .text("hello")), "hello")
        XCTAssertNil(LastPaste.restored(after: .unknown))
    }

    func testUndoAsksTheAppOnlyWhereItHidesItsTextAndNothingWasTouched() {
        func way(_ verdict: LastPaste.Verdict, restorable: Bool = true, sameElement: Bool = true, showsText: Bool = true, untouched: Bool = true) -> LastPaste.UndoWay {
            LastPaste.undoWay(verdict, restorable: restorable, sameElement: sameElement, showsText: showsText, untouched: untouched)
        }
        XCTAssertEqual(way(.ready), .takeOut)
        XCTAssertEqual(way(.ready, untouched: false), .takeOut, "The field shows the paste is still there")
        XCTAssertEqual(way(.ready, restorable: false), .appUndo)
        XCTAssertEqual(way(.ready, restorable: false, untouched: false), .cantBringBack)
        XCTAssertEqual(way(.textChanged, showsText: false), .appUndo, "Sublime Text")
        XCTAssertEqual(way(.otherField, showsText: false), .appUndo, "Its window is named after the text")
        XCTAssertEqual(way(.textChanged, showsText: false, untouched: false), .cantSee, "⌘Z would undo what was typed")
        XCTAssertEqual(way(.otherField, sameElement: false, showsText: false), .changed)
        XCTAssertEqual(way(.textChanged), .changed)
        XCTAssertEqual(way(.expired, showsText: false), .changed)
    }

    private let text = "Ciao Marco, ci vediamo domani."

    func testAPasteIsReadyWhileItIsRecentInTheSameFieldAndStillBeforeTheCursor() {
        XCTAssertEqual(LastPaste.verdict(pasted: text, age: 5, window: LastPaste.editWindow, sameField: true, before: text), .ready)
        XCTAssertEqual(LastPaste.verdict(pasted: text, age: 30, window: LastPaste.editWindow, sameField: true, before: text), .ready, "The edge counts")
        XCTAssertEqual(LastPaste.verdict(pasted: text, age: 30.1, window: LastPaste.editWindow, sameField: true, before: text), .expired)
    }

    func testEditingGetsHalfAMinuteAndUndoingAMinute() {
        XCTAssertEqual(LastPaste.editWindow, 30); XCTAssertEqual(LastPaste.undoWindow, 60)
        XCTAssertEqual(LastPaste.verdict(pasted: text, age: 45, window: LastPaste.editWindow, sameField: true, before: text), .expired)
        XCTAssertEqual(LastPaste.verdict(pasted: text, age: 45, window: LastPaste.undoWindow, sameField: true, before: text), .ready)
        XCTAssertEqual(LastPaste.verdict(pasted: text, age: 61, window: LastPaste.undoWindow, sameField: true, before: text), .expired)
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

    func testTheUndoKeysAreFreeAndKeptWhenSettingsAreOlder() throws {
        XCTAssertEqual(KeyBindings().undoLast, .controlCommandZ)
        XCTAssertNil(KeyBinding.controlCommandZ.problem(hold: false))
        XCTAssertTrue(KeyBinding.controlCommandZ.knownUsers.isEmpty)
        XCTAssertTrue(KeyTarget.actions.allSatisfy { $0 == .undoLast || KeyBindings()[$0]?.sameKeys(as: .controlCommandZ) != true }, "No other action has them")
        XCTAssertFalse(KeyTarget.undoLast.hold)
        var keys = KeyBindings(); keys.undoLast = nil
        XCTAssertNil(try JSONDecoder().decode(KeyBindings.self, from: JSONEncoder().encode(keys)).undoLast, "No keys on purpose is remembered")
        let older = try JSONDecoder().decode(KeyBindings.self, from: Data(#"{"dictation":{"label":"fn","modifiers":16}}"#.utf8))
        XCTAssertEqual(older.undoLast, .controlCommandZ, "Settings written before it get the standard keys")
    }

    func testReturnOnTheAnswerBoxDoesWhatItsMainButtonSays() {
        XCTAssertEqual(AnswerReturn.of(files: false, text: true, canInsert: true), .insert)
        XCTAssertEqual(AnswerReturn.of(files: false, text: true, canInsert: false), .copy)
        XCTAssertEqual(AnswerReturn.of(files: true, text: false, canInsert: false), .openFile)
        XCTAssertEqual(AnswerReturn.of(files: false, text: false, canInsert: true), .close, "nothing to use: the box only closes")
    }
}
