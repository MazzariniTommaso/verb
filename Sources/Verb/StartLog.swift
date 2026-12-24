import Foundation
import os
import VerbCore

/// Where the time goes between the dictation keys going down and the first word being heard.
/// One notice per step, with the milliseconds since the keys went down: only numbers, bundle
/// identifiers, accessibility roles and verdicts, never a title, an address or any text. Watch it with
///
///     /usr/bin/log stream --predicate 'subsystem == "app.verb.dictation" AND category == "start"'
@MainActor enum StartLog {
    private static let log = Logger(subsystem: "app.verb.dictation", category: "start")
    private static var origin: DispatchTime?

    /// The keys went down. A start without a wait, such as the toggle, begins its own count.
    static func pending(_ mode: CaptureMode) { origin = .now(); mark("pending", "\(mode)") }
    static func down(_ mode: CaptureMode) {
        if let origin, DispatchTime.now().uptimeNanoseconds - origin.uptimeNanoseconds < 5_000_000_000 {} else { origin = .now() }
        mark("down", "\(mode)")
    }
    /// The audio system's first-use cost was paid away from the main thread: milliseconds it took, and since launch.
    static func warmedUp(took: Int, launch: DispatchTime) {
        log.notice("audio warm-up done \(Int((DispatchTime.now().uptimeNanoseconds - launch.uptimeNanoseconds) / 1_000_000)) ms after launch · took \(took) ms")
    }
    static func mark(_ step: String, _ detail: String = "") {
        guard let origin else { return }
        let ms = Int((DispatchTime.now().uptimeNanoseconds - origin.uptimeNanoseconds) / 1_000_000)
        log.notice("\(step, privacy: .public) \(ms) ms\(detail.isEmpty ? "" : " · " + detail, privacy: .public)")
    }
}

/// Where the time goes after the keys come up, and why a dictation that failed did. One notice per
/// step, with the milliseconds since the keys went up: only numbers, model names, bundle
/// identifiers and the kind of error, never a word that was said. Watch it with
///
///     /usr/bin/log stream --predicate 'subsystem == "app.verb.dictation" AND (category == "start" OR category == "run")'
@MainActor enum RunLog {
    private static let log = Logger(subsystem: "app.verb.dictation", category: "run")
    /// One dictation's clock and what its recording was like, kept until it ends.
    private struct Trace { var origin = DispatchTime.now(); var duration = 0.0, peak: Float = 0, voiced = 0.0 }
    private static var traces: [UUID: Trace] = [:]

    private static func say(_ text: String, error: Bool = false) { if error { log.error("\(text, privacy: .public)") } else { log.notice("\(text, privacy: .public)") } }
    private static func ms(_ trace: Trace) -> Int { Int((DispatchTime.now().uptimeNanoseconds - trace.origin.uptimeNanoseconds) / 1_000_000) }
    /// The keys came up, or the stop was asked for: the count starts.
    static func keyUp(_ id: UUID) { traces[id] = Trace(); say("key up 0 ms") }
    /// The recording ended and was measured. A recording written again from History counts from here.
    static func recorded(_ id: UUID, duration: Double, peak: Float, voiced: Double) {
        var trace = traces[id] ?? Trace()
        trace.duration = duration; trace.peak = peak; trace.voiced = voiced
        traces[id] = trace
        say("recorded \(ms(trace)) ms · \(String(format: "%.2f", duration)) s, \(Int(duration * 16_000)) samples, peak \(String(format: "%.4f", peak)), voiced \(String(format: "%.2f", voiced))")
    }
    static func mark(_ id: UUID, _ step: String, _ detail: String = "") {
        let trace = traces[id] ?? { let new = Trace(); traces[id] = new; return new }()
        say("\(step) \(ms(trace)) ms\(detail.isEmpty ? "" : " · " + detail)")
    }
    /// The undo keys: how the paste is taken out, or why not.
    static func undo(_ way: String, app: String) { say("undo \(way) · app \(app)") }
    /// What a subscription CLI's call reports (launched, first output, ended), as marks of one dictation.
    /// No text, only the step.
    static func tracer(_ id: UUID) -> @Sendable (String) -> Void { { step in Task { @MainActor in mark(id, step) } } }
    /// A recording that was set aside before it was written: why.
    static func dropped(_ id: UUID, _ reason: String) { mark(id, "dropped", reason) }
    /// A dictation that failed: the phase it was in, the kind of error, and what the recording was like.
    static func failed(_ id: UUID, phase: String, error: Error) {
        let trace = traces[id] ?? Trace()
        // A message of Verb's own is fixed text; any other error is named by its type and code.
        let reason = (error as? VerbError)?.message ?? { let ns = error as NSError; return "\(type(of: error)) \(ns.domain) \(ns.code)" }()
        say("failed \(ms(trace)) ms · phase \(phase), \(reason), recording \(String(format: "%.2f", trace.duration)) s, \(Int(trace.duration * 16_000)) samples, peak \(String(format: "%.4f", trace.peak)), voiced \(String(format: "%.2f", trace.voiced))", error: true)
    }
    static func done(_ id: UUID, _ outcome: String) { mark(id, "done", outcome); traces[id] = nil }
}
