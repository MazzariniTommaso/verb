import Foundation

/// The text Verb last put into a field, and whether it is still right where it went, so ⌃⌥ can
/// edit it as if it were selected and ⌃⌘Z can take it back. Nothing is guessed: the field must be
/// the same, the time short, and the characters before the cursor exactly those pasted.
public enum LastPaste {
    /// ⌃⌥ with nothing selected edits a dictation made this recently.
    public static let editWindow: TimeInterval = 30
    /// ⌃⌘Z takes back a paste made this recently.
    public static let undoWindow: TimeInterval = 60

    public enum Verdict: Equatable, Sendable {
        /// The paste is right before the cursor of the field in front.
        case ready
        /// Nothing was pasted, or too long ago.
        case expired
        /// Another field, or another window of the same app, is in front.
        case otherField
        /// The field no longer holds the paste before the cursor: it was edited, or the cursor moved.
        case textChanged
    }

    /// `sameField` and `before`, which is what the field holds right before the cursor, as long as
    /// the paste was, cost calls to the app: each is read only once the checks before it pass.
    public static func verdict(pasted: String?, age: TimeInterval, window: TimeInterval, sameField: @autoclosure () -> Bool, before: @autoclosure () -> String?) -> Verdict {
        guard let pasted, !pasted.isEmpty, age >= 0, age <= window else { return .expired }
        guard sameField() else { return .otherField }
        return before() == pasted ? .ready : .textChanged
    }

    /// What a paste took the place of, in a field that had text selected.
    public enum Replaced: Equatable, Sendable {
        case nothing
        case text(String)
        /// The field didn't say, or said there was a selection and not what it held.
        case unknown

        /// From what the field said just before the paste: how long its selection was, and the
        /// text in it. `copied` is a selection read by copying it, which the field doesn't show.
        public static func seen(selectionLength: Int?, selected: String?, copied: String?) -> Replaced {
            if let copied { return .text(copied) }
            if selectionLength == 0 { return .nothing }
            guard selectionLength != nil, let selected, !selected.isEmpty else { return .unknown }
            return .text(selected)
        }
    }

    /// What goes back where the paste was; nil when what it replaced can't be brought back, and
    /// taking the paste out would leave neither.
    public static func restored(after replaced: Replaced) -> String? {
        switch replaced {
        case .nothing: ""
        case .text(let text): text
        case .unknown: nil
        }
    }

    /// How ⌃⌘Z takes the paste out.
    public enum UndoWay: Equatable, Sendable {
        /// Verb selects the paste and puts back what it replaced.
        case takeOut
        /// The app's own ⌘Z: nothing was typed or clicked since the paste, so the paste is what it undoes.
        case appUndo
        /// The paste is gone, too old, or no longer right before the cursor.
        case changed
        /// It is there, and what it replaced can't be brought back.
        case cantBringBack
        /// The app doesn't show its text, and something was typed or clicked since.
        case cantSee
    }

    /// `sameElement`: what has the focus is what the paste went to. `showsText`: the app lets its text be
    /// read there; Sublime Text and many Electron apps don't. `untouched`: no key and no click of yours
    /// since the paste, in an app whose ⌘Z undoes text.
    public static func undoWay(_ verdict: Verdict, restorable: Bool, sameElement: Bool, showsText: Bool, untouched: Bool) -> UndoWay {
        switch verdict {
        case .expired: .changed
        case .ready: restorable ? .takeOut : untouched ? .appUndo : .cantBringBack
        // The window's title may have changed with the text: only the element counts here.
        case .otherField, .textChanged: !sameElement || showsText ? .changed : untouched ? .appUndo : .cantSee
        }
    }

    /// Whether an edit of the last dictation may select it now: it is still right where it went, and
    /// no key is held, so what you type meanwhile can't replace it.
    public static func maySelect(_ verdict: Verdict, keysHeld: Bool) -> Bool { verdict == .ready && !keysHeld }

    /// Whether the cursor goes back once an edit that selected the dictation ends: always, unless the
    /// new text was sent to the app, which pastes it over that selection, late perhaps.
    public static func putsCursorBack(selected: Bool, pasteSent: Bool) -> Bool { selected && !pasteSent }

    /// Whether the field holds again what the paste replaced. `overBack` is what it now holds where
    /// the paste was, as long as `back`; `overPaste`, as long as the paste. An app may say yes to a
    /// change without making it, and `back` may be the beginning of the paste.
    public static func isUndone(pasted: String, back: String, overBack: String?, overPaste: String?) -> Bool {
        if back.isEmpty { return overPaste != pasted }
        return overBack == back && (length(of: back) >= length(of: pasted) || overPaste != pasted)
    }

    /// The paste's length as a field counts it: in UTF-16 units, the way Accessibility ranges run.
    public static func length(of pasted: String) -> Int { pasted.utf16.count }
}
