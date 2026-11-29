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
