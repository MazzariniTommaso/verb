import Foundation

/// One thing the overlay said that a passing glance could miss. Only the sentence and the id of
/// the dictation it is about: never the dictated text, and nothing read from other apps.
public struct ActivityEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var date: Date
    public var level: EventLevel
    /// In English, translated when shown, like the other messages from the engine.
    public var message: String
    public var dictation: UUID?

    public init(id: UUID = UUID(), date: Date, level: EventLevel, message: String, dictation: UUID? = nil) {
        self.id = id; self.date = date; self.level = level; self.message = message; self.dictation = dictation
    }
}

/// The events of the last days that were to read, to decide or blocking, newest first.
public struct ActivityLog: Codable, Equatable, Sendable {
    public static let capacity = 200
    public static let keptFor: TimeInterval = 30 * 86400

    public var entries: [ActivityEntry] = []

    public init() {}

    /// Adds an event if its level is kept in Activity, and lets go of what is too old or too many.
    public mutating func add(_ message: String, level: EventLevel, dictation: UUID? = nil, at date: Date = Date()) {
        guard level.keptInActivity else { return }
        entries.insert(ActivityEntry(date: date, level: level, message: message, dictation: dictation), at: 0)
        entries.removeAll { date.timeIntervalSince($0.date) > Self.keptFor }
        if entries.count > Self.capacity { entries.removeLast(entries.count - Self.capacity) }
    }
}
