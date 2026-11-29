import Foundation

/// What each key does with what is selected where it went down. fn dictates; ⌃⌥ only edits a
/// selection and asks for one when there is none; ⌥⌘ takes every request: Mac actions, drafts
/// written at the cursor and answers in the box.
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
    public enum Action: Equatable, Sendable { case dictate, edit, request, selectFirst }

    public static func action(for key: CaptureMode, selection: Selection) -> Action {
        switch key {
        case .dictation: return .dictate
        case .ask: return .request
        case .command: return selection == .none ? .selectFirst : .edit
        }
    }

    /// The selection as the field shows it. `cursorOnly`: the field says its cursor has no
    /// selection with it; `canEdit`: there is a field to write in.
    public static func selection(text: String, cursorOnly: Bool, canEdit: Bool) -> Selection {
        if !text.isEmpty { return .text }
        return cursorOnly || !canEdit ? .none : .unknown
    }
}
