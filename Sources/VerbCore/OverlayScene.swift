import Foundation

/// What is going on, as the overlay needs to know it, in plain values.
public struct OverlayFacts: Equatable, Sendable {
    public enum Activity: Equatable, Sendable { case idle, recording, working }
    public enum Mode: Equatable, Sendable { case dictation, edit, ask }
    /// How the last dictation or action ended, while the overlay still says so.
    public enum Ending: Equatable, Sendable { case none, delivered, asSaid, copied, pasted, notPasted, failed, cancelled, empty, hint, learned }
    public enum Prompt: Equatable, Sendable { case meetingOffer, callEnded, coach, suggestion }
    public enum Meeting: Equatable, Sendable {
        case idle, recording, writing
        /// A meeting is on: the overlay stays in view, at the top and at the bottom, until it ends.
        public var staysInView: Bool { self != .idle }
    }
    /// What stops dictation until it is fixed. Secure input carries no app name here: the app
    /// reads it for the sentence.
    public enum Blocked: Equatable, Sendable { case accessibility, secureInput, microphone }

    public var activity: Activity = .idle
    public var mode: Mode = .dictation
    /// The writing model rewrites a selection: a voice edit or a transform.
    public var rewriting = false
    /// Words of the live preview to show while you speak.
    public var words = false
    /// Seconds left before a hands-free dictation ends on silence.
    public var silenceLeft: Int?
    /// A long recording waits for a second Escape.
    public var armedCancel = false
    /// The keys went down while the last dictation was still being written.
    public var waitBusy = false
    /// A dictation is still being written while the next one is recorded.
    public var writingBehind = false
    public var ending: Ending = .none
    /// A cancelled dictation can still be written down.
    public var restorable = false
    public var prompt: Prompt?
    /// An answer, a search's files or a question being asked, in the box.
    public var answer = false
    /// A dictation that found no field waits in the box.
    public var paste = false
    public var pasteCopied = false
    public var meeting: Meeting = .idle
    public var blocked: Blocked?
    /// The pointer is over the overlay.
    public var hovering = false
    /// A message's words are still on: they show for a few seconds, then only its symbol.
    public var messageFresh = true

    public init() {}
}

/// What the overlay shows in every style. Beside the notch, or on the closed capsule, only
/// symbols, numbers and keys: `lead` says what is happening, `trail` how much or how. Words
/// appear only when the overlay opens, as `body`.
public struct OverlayScene: Equatable, Sendable {
    public enum Lead: Equatable, Sendable {
        case mark, recording, editing, asking, working, rewriting
        case done(asSaid: Bool), copied, pasted, notPasted, noSpeech, cancelled, failed, hint, learned
        case meeting, writingNotes, call, callEnded, coach, dictionary, paste, answer, blocked
    }
    public enum Trail: Equatable, Sendable {
        case none
        /// The dictation key, to say how to start.
        case key
        /// The recording's time and the stop button.
        case stop
        /// The meeting's time.
        case time
        /// The seconds before a hands-free dictation ends, and the stop button.
        case countdown(Int)
        case close
        /// The box's text was copied.
        case copied
    }
    public enum Body: Equatable, Sendable {
        case none
        /// What you are saying, as it is heard; with `edit`, an instruction for the selection.
        case words(edit: Bool)
        /// The live words, and that the dictation is about to end on silence.
        case silence
        /// One sentence, for a few seconds.
        case message
        /// A sentence with its buttons: Restore, Show why, Record, Stop, Add.
        case choice
        /// The box with a dictation that found no field.
        case paste
        /// The box with a question and its answer.
        case answer
        /// What the symbol means, with its button, while the pointer is over it.
        case detail
    }

    public var lead: Lead?
    public var trail: Trail = .none
    public var body: Body = .none
    /// A dictation said before this one is still being written: a small mark beside the symbol.
    public var behind = false

    public init(lead: Lead? = nil, trail: Trail = .none, body: Body = .none, behind: Bool = false) { self.lead = lead; self.trail = trail; self.body = body; self.behind = behind }

    /// Nothing to show: the overlay hides, or under a notch only the notch remains.
    public var isEmpty: Bool { lead == nil && body == .none }
    /// Open, with words below the notch or above the capsule's row.
    public var isOpen: Bool { body != .none }

    public static func of(_ facts: OverlayFacts) -> OverlayScene {
        var scene = shown(facts)
        scene.behind = facts.activity == .recording && facts.writingBehind
        return scene
    }
    private static func shown(_ facts: OverlayFacts) -> OverlayScene {
        switch facts.activity {
        case .recording:
            let lead: Lead = facts.mode == .edit ? .editing : .recording
            // A question opens the box at once, and the words are written there as you speak.
            if facts.mode == .ask { return OverlayScene(lead: .recording, trail: .stop, body: .answer) }
            if facts.armedCancel { return OverlayScene(lead: lead, trail: .stop, body: .message) }
            if let left = facts.silenceLeft { return OverlayScene(lead: lead, trail: .countdown(left), body: .silence) }
            if facts.words { return OverlayScene(lead: lead, trail: .stop, body: .words(edit: facts.mode == .edit)) }
            return OverlayScene(lead: lead, trail: .stop)
        case .working:
            if facts.answer { return OverlayScene(lead: .working, trail: .close, body: .answer) }
            if facts.waitBusy { return OverlayScene(lead: .working, body: .message) }
            return OverlayScene(lead: facts.rewriting ? .rewriting : .working, body: facts.hovering ? .detail : .none)
        case .idle:
            break
        }
        // Something stops dictation and nothing that asks for an answer is showing: it stays until fixed.
        if EventLevel.of(facts) == .blocking { return OverlayScene(lead: .blocked, body: facts.hovering ? .detail : .none) }
        if facts.answer { return OverlayScene(lead: .answer, trail: .close, body: .answer) }
        if facts.paste { return OverlayScene(lead: .paste, trail: facts.pasteCopied ? .copied : .close, body: .paste) }
        if let prompt = facts.prompt {
            let lead: Lead = switch prompt { case .meetingOffer: .call; case .callEnded: .callEnded; case .coach: .coach; case .suggestion: .dictionary }
            return OverlayScene(lead: lead, trail: .close, body: .choice)
        }
        // A message says its sentence for a few seconds, then keeps only its symbol.
        func message(_ lead: Lead) -> OverlayScene { OverlayScene(lead: lead, body: facts.messageFresh ? .message : .none) }
        switch facts.ending {
        case .failed: return OverlayScene(lead: .failed, trail: .close, body: .choice)
        case .cancelled: return facts.restorable ? OverlayScene(lead: .cancelled, trail: .close, body: .choice) : OverlayScene(lead: .cancelled)
        case .empty: return message(.noSpeech)
        case .hint: return message(.hint)
        case .learned: return message(.learned)
        case .asSaid: return message(.done(asSaid: true))
        case .delivered: return OverlayScene(lead: .done(asSaid: false))
        case .copied: return OverlayScene(lead: .copied)
        case .pasted: return OverlayScene(lead: .pasted)
        // Not pasted, and nothing waiting in the box. The clipboard is left alone, so it says so
        // instead of showing the copied symbol: the text waits as the last dictation, for ⌃⌘V.
        case .notPasted: return message(.notPasted)
        case .none: break
        }
        switch facts.meeting {
        case .recording: return OverlayScene(lead: .meeting, trail: .time, body: facts.hovering ? .detail : .none)
        case .writing: return OverlayScene(lead: .writingNotes, body: facts.hovering ? .detail : .none)
        case .idle: break
        }
        return facts.hovering ? OverlayScene(lead: .mark, trail: .key) : OverlayScene()
    }
}

/// The voice as four dots that stretch into capsules, from the level of this moment only: no
/// history, so they follow the voice without waiting.
public enum VoiceDots {
    public static let count = 4
    /// How much each dot takes of the level, the middle ones most.
    static let weights = [0.7, 1, 0.85, 0.6]
    /// Each dot's height, from `low` when silent to `high` at full voice. `time` adds a small
    /// sway of its own to each, so a steady voice still looks alive.
    public static func heights(level: Double, time: Double, low: Double = 5, high: Double = 18) -> [Double] {
        let level = min(1, max(0, level))
        return weights.enumerated().map { index, weight in
            let sway = 0.82 + 0.18 * sin(time * (8 + Double(index) * 3.1) + Double(index) * 2)
            return low + (high - low) * min(1, level * weight * sway * 1.2)
        }
    }
}

/// The room beside the notch in the menu bar, so the overlay never covers the menus of the app
/// in front: they grow from the left edge towards the notch.
public enum MenuRoom {
    /// The free width between the last menu and the notch, `margin` kept from the menu. Menus
    /// are given by their right edges, from the screen's left edge.
    public static func free(menuEnds: [Double], notchLeft: Double, margin: Double = 8) -> Double {
        let last = menuEnds.filter { $0 <= notchLeft }.max() ?? 0
        return max(0, notchLeft - last - margin)
    }
    /// Whether the symbol for the left side fits there; when it doesn't, it goes first on the
    /// right, where the menu bar is almost always free. With no measure, it fits.
    public static func leftFits(_ width: Double, free: Double?) -> Bool { free.map { width <= $0 } ?? true }
}

/// How much an event asks of you, from L0 to L4. The level alone decides how long the overlay
/// keeps it, whether a pointer over it holds it, whether it is kept in Activity and whether it
/// becomes a notification, so no event picks its own timing.
public enum EventLevel: Int, CaseIterable, Comparable, Codable, Sendable {
    /// The result is the proof: text that went in.
    case silent
    /// A symbol and a value: copied, pasted, a word learned.
    case passing
    /// A sentence to read: why nothing was written.
    case read
    /// Buttons that wait for an answer: restore, the box, a call to record.
    case decide
    /// Something stops dictation until it is fixed.
    case blocking

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    /// Seconds the overlay keeps it; nil while it waits for an answer, or is still on offer.
    public var seconds: Double? {
        switch self {
        case .silent: 0.8
        case .passing: 2
        case .read: 6
        case .decide, .blocking: nil
        }
    }
    public var heldUnderPointer: Bool { self >= .read }
    public var keptInActivity: Bool { self >= .read }
    public var notifies: Bool { self == .blocking }

    /// The level of what the overlay shows once nothing is being recorded or written. A blocked
    /// state takes the rest of the time: below a choice, and never over a recording or a meeting.
    public static func of(_ facts: OverlayFacts) -> EventLevel {
        let shown = showing(facts)
        return facts.blocked != nil && facts.activity == .idle && facts.meeting == .idle && shown < .decide ? .blocking : shown
    }
    private static func showing(_ facts: OverlayFacts) -> EventLevel {
        if facts.answer || facts.paste { return .decide }
        if let prompt = facts.prompt { return prompt == .suggestion ? .read : .decide }
        switch facts.ending {
        case .none, .delivered: return .silent
        case .asSaid, .copied, .pasted, .learned: return .passing
        case .cancelled: return facts.restorable ? .decide : .passing
        case .failed: return .decide
        // shortcut: the not-pasted message has no buttons yet, so it can't wait for an answer; L3 once the island gives it Copy and Paste.
        case .empty, .hint, .notPasted: return .read
        }
    }
}
