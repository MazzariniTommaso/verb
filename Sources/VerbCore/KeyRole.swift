import Foundation

/// What each key does with what is selected where it went down. fn dictates; ⌃⌥ only edits a
/// selection, or the dictation just made when it is still right before the cursor, and asks for
/// a selection otherwise; ⌥⌘ takes every request: Mac actions, drafts written at the cursor and
/// answers in the box, about the selection if there is one.
public enum KeyRole {
    /// What is selected in the field the keys went down in.
    public enum Selection: Equatable, Sendable {
        /// Some text is selected.
        case text
        /// Nothing is: the cursor alone, or nowhere to write.
        case none
        /// An app that doesn't show its selection: it is read by copying, once you have spoken.
        case unknown
    }
    /// `editLastDictation`: nothing is selected, but the last dictation is still where it went:
    /// it is edited as a selection would be, and selected only as the new text goes in.
    public enum Action: Equatable, Sendable { case dictate, edit, editLastDictation, request, selectFirst }

    /// `lastPaste` is whether the last paste is still right before the cursor (see `LastPaste`).
    public static func action(for key: CaptureMode, selection: Selection, lastPaste: LastPaste.Verdict? = nil) -> Action {
        switch key {
        case .dictation: return .dictate
        case .ask: return .request
        case .command:
            guard selection == .none else { return .edit }
            return lastPaste == .ready ? .editLastDictation : .selectFirst
        }
    }

    /// The selection as the field shows it. `cursorOnly`: the field says its cursor has no
    /// selection with it; `canEdit`: there is a field to write in.
    public static func selection(text: String, cursorOnly: Bool, canEdit: Bool) -> Selection {
        if !text.isEmpty { return .text }
        return cursorOnly || !canEdit ? .none : .unknown
    }
}
