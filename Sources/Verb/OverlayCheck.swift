import AppKit
import SwiftUI
import VerbCore

/// Checks that the overlay's panel always fits what the overlay shows, in the real panel, kept
/// invisible, on every screen, with a throwaway profile and no microphone, keyboard tap or model:
///
///     .build/release/Verb --check-overlay /path/to/result.txt
///
/// Every state the snapshots render is shown in turn, as in a session, and then the changes of
/// shape a session goes through, up and down: the overlay appears, its size is reported, the panel
/// fits. For each, a tenth of a second after the change, before its movement is over, the panel
/// already holds the new shape (and the old one while it leaves); when it has settled it is as
/// large as the overlay, in whole points rounded up; and it lies inside the screen's visible
/// area. What happened is written to the file, and Verb quits.
@MainActor enum OverlayCheck {
    static func run(_ delegate: AppDelegate, output: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("verb-overlay-check-" + UUID().uuidString, isDirectory: true)
        guard let model = try? AppModel(dataDirectory: root, services: false) else { NSApp.terminate(nil); return }
        delegate.model = model
        ShimmerText.still = true
        let t = Lang(language: .english)
        model.settings.interfaceOptions.language = .english
        model.microphoneGranted = true; model.speechInstalled = true
        let panel = delegate.makeOverlayPanel(model)
        delegate.overlay = panel
        panel.alphaValue = 0
        var lines: [String] = [], failures = 0
        func after(_ seconds: Double, _ step: @escaping @MainActor () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated(step) } }
        func text(_ size: CGSize) -> String { "\(Int(size.width.rounded())) × \(Int(size.height.rounded()))" }
        /// What the overlay needs, measured apart from the panel.
        func wanted() -> CGSize {
            NSHostingView(rootView: OverlayView(meter: model.meter).environment(\.overlayRoom, delegate.room.visible).environmentObject(model).environmentObject(delegate.hover)).fittingSize
        }

        let states = Snapshots.overlayStates(model, t)
        func state(_ name: String) -> Snapshots.OverlayState { states.first { $0.name == name }! }
        // Every state shown from nothing; then the changes of shape a session goes through, up and down.
        let changes = [("answer", "words"), ("words", "answer"), ("answer", "recording"), ("message-failed", "recording"), ("recording", "message-failed"), ("words", "message-failed")]
        var queue: [(screen: NSScreen, index: Int, from: Snapshots.OverlayState?, to: Snapshots.OverlayState)] = []
        for (index, screen) in NSScreen.screens.enumerated() {
            for state in states { queue.append((screen, index, nil, state)) }
            for (from, to) in changes { queue.append((screen, index, state(from), state(to))) }
        }

        func finish() {
            lines.append(failures == 0 ? "All checks passed." : "\(failures) checks failed.")
            try? lines.joined(separator: "\n").appending("\n").write(to: output, atomically: true, encoding: .utf8)
            panel.orderOut(nil)
            ShimmerText.still = false
            try? FileManager.default.removeItem(at: root)
            NSApp.terminate(nil)
        }
        func next() {
            guard !queue.isEmpty else { finish(); return }
            let (screen, index, from, to) = queue.removeFirst()
            // Nothing showing, as between two sessions: the panel is hidden and has no screen.
            Snapshots.calm(model)
            delegate.sessionScreen = nil
            panel.orderOut(nil)
            func measure() {
                let visible = screen.visibleFrame
                // What the overlay needs, held to the room the screen leaves, as OverlayScreen.frame does.
                let room = visible.insetBy(dx: 8, dy: 8).size
                func limited(_ size: CGSize) -> CGSize { CGSize(width: min(size.width, room.width), height: min(size.height, room.height)) }
                let before = panel.frame.size
                to.apply()
                delegate.showOverlay(reduceMotion: true)
                // Within a few frames, before the movement of 0.2 s is over: the panel must already hold the new shape,
                // and the old one while it leaves. Not a point less than either.
                after(0.1) {
                    let early = panel.frame
                    let need = limited(wanted().rounded(.up)), old = from == nil ? CGSize.zero : limited(before)
                    let roomy = early.width >= max(need.width, old.width) - 1.5 && early.height >= max(need.height, old.height) - 1.5
                    after(0.6) {
                        let have = panel.frame.size
                        let settled = limited(wanted().rounded(.up))
                        // A point and a half of give: fittingSize rounds, and a running clock changes a digit's width.
                        let sized = abs(settled.width - have.width) <= 1.5 && abs(settled.height - have.height) <= 1.5
                        let inside = visible.contains(panel.frame) && visible.contains(early)
                        let passed = sized && inside && roomy
                        if !passed { failures += 1 }
                        lines.append((passed ? "PASS  " : "FAIL  ") + "screen \(index + 1) · " + (from.map { "\($0.name) → " } ?? "") + to.name
                                     + " · panel \(text(have)), overlay \(text(settled)), after 0.1 s \(text(early.size))"
                                     + (sized ? "" : " · not the overlay's size") + (roomy ? "" : " · too small while it moved") + (inside ? "" : " · outside the screen"))
                        next()
                    }
                }
            }
            after(0.15) {
                // The dictation's window is on this screen, as it is when a session begins.
                model.overlayWindow = screen.frame
                if let from {
                    from.apply(); delegate.showOverlay(reduceMotion: true)
                    after(0.6) { measure() }
                } else { measure() }
            }
        }
        after(0.3) { next() }
    }
}

private extension CGSize {
    func rounded(_ rule: FloatingPointRoundingRule) -> CGSize { CGSize(width: width.rounded(rule), height: height.rounded(rule)) }
}
