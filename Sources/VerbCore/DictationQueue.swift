import Foundation

/// Dictations that were said while the one before was still being written. One is written at a
/// time, in the order they arrived, and at most `capacity` wait behind the running one.
public struct DictationQueue<ID: Hashable & Sendable>: Sendable {
    public enum Entry: Equatable, Sendable {
        /// Nothing was running: it starts now.
        case runs
        /// It waits for the ones before it.
        case waits
        /// Too many are waiting already.
        case refused
    }

    /// How many can wait behind the running one.
    public static var capacity: Int { 3 }

    public private(set) var running: ID?
    public private(set) var waiting: [ID] = []

    public init() {}

    /// Whether another dictation can be taken now.
    public var hasRoom: Bool { running == nil || waiting.count < Self.capacity }

    public mutating func submit(_ id: ID) -> Entry {
        guard running != nil else { running = id; return .runs }
        guard waiting.count < Self.capacity else { return .refused }
        waiting.append(id)
        return .waits
    }

    /// A waiting one is skipped. The running one is not touched: it ends by itself, and `finish` follows.
    public mutating func cancel(_ id: ID) { waiting.removeAll { $0 == id } }

    /// The running one is over. The next in arrival order starts and is returned.
    public mutating func finish(_ id: ID) -> ID? {
        guard running == id else { return nil }
        running = waiting.isEmpty ? nil : waiting.removeFirst()
        return running
    }
}

/// Whether a paste can go while modifier keys are down. Keys held for the next dictation are
/// waited for as long as it lasts; keys that stay down with nothing being recorded are given
/// `limit` seconds, as a keyboard that dropped a key would otherwise hold the paste for ever.
public struct PasteWait: Sendable {
    public enum Decision: Equatable, Sendable { case go, wait, giveUp }

    public var limit: Double
    private var stuck = 0.0

    public init(limit: Double = 8) { self.limit = limit }

    /// One look at the keys, `elapsed` seconds after the last.
    public mutating func step(keysDown: Bool, recording: Bool, elapsed: Double) -> Decision {
        guard keysDown else { return .go }
        guard !recording else { stuck = 0; return .wait }
        stuck += elapsed
        return stuck >= limit ? .giveUp : .wait
    }
}
