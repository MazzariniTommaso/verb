import Foundation

/// Whether the box or the answer card may take Return and Escape. It takes them only as the
/// first keys after it appears: once a key or a click has come, the user has moved on, and a
/// card that finishes later, or a box that waited while the next dictation was said, must not
/// take them back.
public struct ArmedKeys: Sendable, Equatable {
    private var movedOn = false
    public init() {}
    /// A new box or card is shown.
    public mutating func appeared() { movedOn = false }
    /// A key or a click came.
    public mutating func inputCame() { movedOn = true }
    /// Whether the keys may be armed now.
    public var mayArm: Bool { !movedOn }
}

/// How long after the keys of a voice edit, a request or a dictation went down another key
/// still shows they were for a shortcut.
public enum UnspokenHold {
    /// By the keys held, not by what they turned into: ⌃⌥ with nothing selected becomes a
    /// request, and is as slow to press as ever. Several modifiers are often the start of
    /// another shortcut and take longer to be sure of; fn alone, or a key, is quick.
    public static func window(for binding: KeyBinding?) -> Double {
        guard let binding, binding.isModifierOnly, binding.modifiers.count >= 2 else { return 1.5 }
        return 3
    }
}
