import AppKit
import SwiftUI
import VerbCore

/// Checks that the overlay's panel always fits what the overlay shows, in the real panel, kept
/// invisible, on every screen, with a throwaway profile and no microphone, keyboard tap or model:
///
///     .build/release/Verb --check-overlay /path/to/result.txt
///
/// Every state the snapshots render is shown in turn, as in a session: the overlay appears, its
/// size is reported, the panel fits. For each, the panel is as large as the overlay, in whole
/// points rounded up (to a point and a half), and lies inside the screen's visible area. What happened is written to the file, and
/// Verb quits.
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
            NSHostingView(rootView: OverlayView(meter: model.meter).environmentObject(model).environmentObject(delegate.hover)).fittingSize
        }

        let states = Snapshots.overlayStates(model, t)
        let screens = NSScreen.screens
        var queue: [(screen: NSScreen, index: Int, state: Snapshots.OverlayState)] = []
        for (index, screen) in screens.enumerated() { for state in states { queue.append((screen, index, state)) } }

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
            let (screen, index, state) = queue.removeFirst()
            // Nothing showing, as between two sessions: the panel is hidden and has no screen.
            Snapshots.calm(model)
            delegate.sessionScreen = nil
            panel.orderOut(nil)
            after(0.15) {
                // The dictation's window is on this screen, as it is when a session begins.
                model.overlayWindow = screen.frame
                state.apply()
                delegate.showOverlay(reduceMotion: true)
                after(0.6) {
                    let need = wanted().rounded(.up), have = panel.frame.size, visible = screen.visibleFrame
                    let inside = visible.contains(panel.frame)
                    // A state larger than the screen's room is held to the room, as OverlayScreen.frame does.
                    // A point and a half of give: fittingSize rounds, and a running clock changes a digit's width.
                    let room = visible.insetBy(dx: 8, dy: 8).size
                    let limited = CGSize(width: min(need.width, room.width), height: min(need.height, room.height))
                    let sizedToRoom = abs(limited.width - have.width) <= 1.5 && abs(limited.height - have.height) <= 1.5
                    let passed = sizedToRoom && inside
                    if !passed { failures += 1 }
                    lines.append((passed ? "PASS  " : "FAIL  ") + "screen \(index + 1) · \(state.name)"
                                 + " · panel \(text(have)), overlay \(text(need))" + (inside ? "" : " · outside the screen"))
                    next()
                }
            }
        }
        after(0.3) { next() }
    }
}

private extension CGSize {
    func rounded(_ rule: FloatingPointRoundingRule) -> CGSize { CGSize(width: width.rounded(rule), height: height.rounded(rule)) }
}
