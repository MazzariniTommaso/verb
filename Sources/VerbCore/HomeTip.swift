import Foundation

/// A small thing Home teaches: it shows on Home only, one at a time, until it is dismissed.
public enum HomeTip: Equatable, Sendable {
    /// Other keys held alone, twice: the dictation keys are the ones to hold.
    case otherKeys
    /// A long text typed by hand: speaking is quicker.
    case sayIt
    /// The guided first message, in an app on this Mac.
    case firstMessage(app: String, bundleID: String)
    /// That message went in.
    case firstMessageDone

    /// What Home shows when `new` comes while `current` is on show. A hint never takes the place
    /// of a tip; the first message takes the place of a hint, or of another app's first message,
    /// and its end takes the place of the message it ends.
    public static func shown(_ new: HomeTip, over current: HomeTip?) -> HomeTip {
        guard let current else { return new }
        switch (current, new) {
        case (.otherKeys, .firstMessage), (.sayIt, .firstMessage), (.firstMessage, .firstMessage), (.firstMessage, .firstMessageDone): return new
        default: return current
        }
    }
}
