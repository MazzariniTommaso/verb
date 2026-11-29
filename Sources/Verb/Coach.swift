import AppKit
import VerbCore

// The first message in an app, with Verb beside you. Chosen at the end of the welcome, Home says
// what to do: open the app, click where you write, then hold the keys and speak. It ends when the
// words go in, or when you close it. Nothing is said over other apps.

extension AppModel {
    /// Apps to try the first dictation in, those on this Mac, in this order.
    var coachApps: [(name: String, bundleID: String)] {
        ["com.apple.MobileSMS", "net.whatsapp.WhatsApp", "com.tinyspeck.slackmacgap", "com.apple.mail", "com.apple.Notes", "ru.keepcoder.Telegram"].compactMap { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { (FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: ""), id) }
        }
    }

    func startCoach(_ bundleID: String) {
        guard runsServices, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        coachTask?.cancel(); coachTask = nil
        tip = HomeTip.shown(.firstMessage(app: name, bundleID: bundleID), over: tip)
    }
    /// The button on the tip: the app opens, and you click where you write.
    func openCoachApp(_ bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
    }

    /// A dictation went into an app: if it is the one being tried, that is the first message done.
    func coachDelivered(bundleID: String) {
        guard case .firstMessage(_, let id)? = tip, id == bundleID else { return }
        tip = HomeTip.shown(.firstMessageDone, over: tip)
        settings.coachingState.firstMessage = true
        coachTask?.cancel()
        coachTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard !Task.isCancelled, let self, self.tip == .firstMessageDone else { return }
            self.tip = nil
        }
    }

    /// × on the tip: it goes, and does not come back until something new calls for one.
    func dismissTip() { coachTask?.cancel(); coachTask = nil; tip = nil }
}
