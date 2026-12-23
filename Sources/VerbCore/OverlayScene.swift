import Foundation

/// What is going on, as the overlay needs to know it, in plain values.
public struct OverlayFacts: Equatable, Sendable {
    public enum Activity: Equatable, Sendable { case idle, recording, working }
    public enum Mode: Equatable, Sendable { case dictation, edit, request }
    public enum Meeting: Equatable, Sendable {
        case idle, recording, writing
        /// A meeting is on: the overlay stays in view until it ends.
        public var staysInView: Bool { self != .idle }
    }
    /// What stops dictation until it is fixed. Said in the overlay only when you press Verb's keys.
    public enum Blocked: Equatable, Sendable { case accessibility, secureInput, microphone }

    /// A sentence the overlay says, with at most one action. Every message looks the same: the
    /// sentence on the left, the action on the right.
    public enum Message: Equatable, Sendable {
        /// A dictation cancelled a moment ago can be written down. Only said while it can.
        case cancelled
        /// The dictation didn't go in: no field, or the field changed. The text waits as the last dictation.
        case notPasted
        /// `retry`: its recording was kept, so it can be written down again.
        case failed(retry: Bool)
        case blocked(Blocked)
        case nothingHeard
        /// A word you retyped, offered for the dictionary.
        case wordOffer
        /// The keys came up while a long recording waits for a second Escape.
        case escapeAgain
        /// The keys went down while the last dictation was still being written.
        case stillWriting
        /// Anything else that has a sentence: a key that couldn't start, a word learned, a text pasted as said.
        case hint
        /// An edit or a request with no writing model to go to. `wordsKept`: something was said.
        case noWriter(WriterProblem, wordsKept: Bool)

        public enum Action: Equatable, Sendable { case restore, retry, openSettings, addWord, openModels }
        public var action: Action? {
            switch self {
            case .cancelled: .restore
            case .noWriter: .openModels
            case .failed(let retry): retry ? .retry : nil
            // Secure input is the other app's to release.
            case .blocked(let reason): reason == .secureInput ? nil : .openSettings
            case .wordOffer: .addWord
            case .notPasted, .nothingHeard, .escapeAgain, .stillWriting, .hint: nil
            }
        }
        /// How long it stays and whether it is kept in Activity.
        public var level: EventLevel {
            switch self {
            case .cancelled, .noWriter: .decide
            // With nothing to press it is read and goes.
            case .failed(let retry): retry ? .decide : .read
            case .notPasted, .blocked, .nothingHeard, .wordOffer, .escapeAgain, .stillWriting, .hint: .read
            }
        }
    }

    public var activity: Activity = .idle
    public var mode: Mode = .dictation
    /// Words of the live preview to show while you speak.
    public var words = false
    /// Seconds left before a hands-free dictation ends on silence.
    public var silenceLeft: Int?
    /// A dictation is still being written while the next one is recorded.
    public var writingBehind = false
    /// A request's answer, a search's files or a question being asked, in the box.
    public var answer = false
    public var meeting: Meeting = .idle
    public var message: Message?

    public init() {}
}

/// What the overlay shows. The closed capsule holds symbols, numbers and keys: `lead` says what is
/// happening, `trail` how much or how. Words appear only when it opens, as `body`: the live words,
/// a message, or the answer box.
public struct OverlayScene: Equatable, Sendable {
    public enum Lead: Equatable, Sendable {
        case recording, editing, working
        case meeting, writingNotes
        /// The box is open with nothing being recorded.
        case answer
    }
    public enum Trail: Equatable, Sendable {
        case none
        /// The recording's time and the stop button.
        case stop
        /// The meeting's time.
        case time
        /// The seconds before a hands-free dictation ends on silence, and the stop button.
        case countdown(Int)
        case close
    }
    public enum Body: Equatable, Sendable {
        case none
        /// What you are saying, as it is heard; with `edit`, an instruction for the selection.
        case words(edit: Bool)
        /// One sentence with at most one action.
        case message(OverlayFacts.Message)
        /// The box with a question and its answer.
        case answer
    }

    public var lead: Lead?
    public var trail: Trail = .none
    public var body: Body = .none
    /// A dictation said before this one is still being written: a small mark beside the symbol.
    public var behind = false

    public init(lead: Lead? = nil, trail: Trail = .none, body: Body = .none, behind: Bool = false) { self.lead = lead; self.trail = trail; self.body = body; self.behind = behind }

    /// Nothing to show: the overlay hides.
    public var isEmpty: Bool { lead == nil && body == .none }
    /// Open, with words above the capsule's row.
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
            // A request opens the box at once, and the words are written there as you speak.
            if facts.mode == .request { return OverlayScene(lead: .recording, trail: .stop, body: .answer) }
            if facts.message == .escapeAgain { return OverlayScene(lead: lead, trail: .stop, body: .message(.escapeAgain)) }
            let trail: Trail = facts.silenceLeft.map { .countdown($0) } ?? .stop
            return OverlayScene(lead: lead, trail: trail, body: facts.words ? .words(edit: facts.mode == .edit) : .none)
        case .working:
            if facts.answer { return OverlayScene(lead: .working, trail: .close, body: .answer) }
            if facts.message == .stillWriting { return OverlayScene(lead: .working, body: .message(.stillWriting)) }
            return OverlayScene(lead: .working)
        case .idle:
            break
        }
        if facts.answer { return OverlayScene(lead: .answer, trail: .close, body: .answer) }
        // A message stands alone, with a way to close it when it has an action to wait for.
        if let message = facts.message { return OverlayScene(trail: message.action == nil ? .none : .close, body: .message(message)) }
        switch facts.meeting {
        case .recording: return OverlayScene(lead: .meeting, trail: .time)
        case .writing: return OverlayScene(lead: .writingNotes)
        case .idle: return OverlayScene()
        }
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

/// The clock of a recording: the time it has run, and in its last minute the time it has left,
/// so the end is said in figures as well as in colour.
public enum RecordingTime {
    public static func isLastMinute(elapsed: Double, limit: Double) -> Bool { elapsed >= limit - 60 }
    public static func label(elapsed: Double, limit: Double) -> String {
        let last = isLastMinute(elapsed: elapsed, limit: limit)
        let seconds = last ? max(0, Int((limit - elapsed).rounded(.up))) : max(0, Int(elapsed))
        return (last ? "−" : "") + String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

/// How much an event asks of you, from L0 to L4. The level alone decides how long the overlay
/// keeps it, whether a pointer over it holds it and whether it is kept in Activity, so no event
/// picks its own timing.
public enum EventLevel: Int, CaseIterable, Comparable, Codable, Sendable {
    /// The result is the proof: text that went in.
    case silent
    /// A symbol and a value.
    case passing
    /// A sentence to read: why nothing was written.
    case read
    /// An action that waits for an answer: restore, retry, the box.
    case decide
    /// Something stops dictation until it is fixed: kept in Activity, and sent as a notification.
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

    /// The level of what the overlay shows once nothing is being recorded or written.
    public static func of(_ facts: OverlayFacts) -> EventLevel {
        facts.answer ? .decide : facts.message?.level ?? .silent
    }
}
