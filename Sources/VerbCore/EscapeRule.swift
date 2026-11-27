import Foundation

/// When Escape belongs to Verb and must not reach the app in front.
public enum EscapeRule {
    /// Escape alone, while a dictation is recorded or being written in front. With ⌘, ⌃, ⌥ or ⇧
    /// held it is another shortcut's (⌥⌘Esc is Force Quit), and anywhere else it stays with the
    /// app, as in Vim or a dialog. The box and the answer card take it through their own armed
    /// keys, with the same modifiers rule.
    public static func takes(modifiers: KeyModifiers, recording: Bool, writing: Bool) -> Bool {
        modifiers.isDisjoint(with: [.command, .control, .option, .shift]) && (recording || writing)
    }
}
