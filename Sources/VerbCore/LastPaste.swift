import Foundation

/// The text Verb last put into a field, and whether it is still right where it went, so ⌃⌥ can
/// edit it as if it were selected. Nothing is guessed: the field must be
/// the same, the time short, and the characters before the cursor exactly those pasted.
public enum LastPaste {
    /// ⌃⌥ with nothing selected edits a dictation made this recently.
    public static let editWindow: TimeInterval = 30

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

    /// Whether an edit of the last dictation may select it now: it is still right where it went, and
    /// no key is held, so what you type meanwhile can't replace it.
    public static func maySelect(_ verdict: Verdict, keysHeld: Bool) -> Bool { verdict == .ready && !keysHeld }

    /// Whether the cursor goes back once an edit that selected the dictation ends: always, unless the
    /// new text was sent to the app, which pastes it over that selection, late perhaps.
    public static func putsCursorBack(selected: Bool, pasteSent: Bool) -> Bool { selected && !pasteSent }

    /// The paste's length as a field counts it: in UTF-16 units, the way Accessibility ranges run.
    public static func length(of pasted: String) -> Int { pasted.utf16.count }
}
