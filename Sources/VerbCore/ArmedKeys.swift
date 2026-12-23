import Foundation

/// Whether the answer box may take Return and Escape. It takes them only as the first keys after
/// it appears: once a key or a click has come, the user has moved on, and a box that finishes
/// later must not take them back.
public struct ArmedKeys: Sendable, Equatable {
    private var movedOn = false
    public init() {}
    /// A new box is shown.
    public mutating func appeared() { movedOn = false }
    /// A key or a click came.
    public mutating func inputCame() { movedOn = true }
    /// Whether the keys may be armed now.
    public var mayArm: Bool { !movedOn }
}

/// What Return does with the answer box: the box's main button is this action.
public enum AnswerReturn: Equatable, Sendable {
    case openFile, insert, copy, close
    public static func of(files: Bool, text: Bool, canInsert: Bool) -> AnswerReturn {
        if files { return .openFile }
        if !text { return .close }
        return canInsert ? .insert : .copy
    }
}

/// How long after the keys of a voice edit, a request or a dictation went down another key
/// still shows they were for a shortcut.
public enum UnspokenHold {
    /// By the keys held. Several modifiers are often the start of another shortcut and take
    /// longer to be sure of; fn alone, or a key, is quick.
    public static func window(for binding: KeyBinding?) -> Double {
        guard let binding, binding.isModifierOnly, binding.modifiers.count >= 2 else { return 1.5 }
        return 3
    }
}
