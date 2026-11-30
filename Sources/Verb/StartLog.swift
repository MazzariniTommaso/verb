import Foundation
import os

/// Where the time goes between the dictation keys going down and the first word being heard.
/// One notice per step, with the milliseconds since the keys went down: only numbers, bundle
/// identifiers, accessibility roles and verdicts, never a title, an address or any text. Watch it with
///
///     /usr/bin/log stream --predicate 'subsystem == "app.verb.dictation" AND category == "start"'
@MainActor enum StartLog {
    private static let log = Logger(subsystem: "app.verb.dictation", category: "start")
    private static var origin: DispatchTime?

    /// The keys went down. A start without a wait, such as the toggle, begins its own count.
    static func pending() { origin = .now(); mark("pending") }
    static func down() {
        if let origin, DispatchTime.now().uptimeNanoseconds - origin.uptimeNanoseconds < 5_000_000_000 {} else { origin = .now() }
        mark("down")
    }
    static func mark(_ step: String, _ detail: String = "") {
        guard let origin else { return }
        let ms = Int((DispatchTime.now().uptimeNanoseconds - origin.uptimeNanoseconds) / 1_000_000)
        log.notice("\(step, privacy: .public) \(ms) ms\(detail.isEmpty ? "" : " · " + detail, privacy: .public)")
    }
}
