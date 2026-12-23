import AppKit
import SwiftUI
import VerbCore

// The overlay stands at the bottom of the screen, above the Dock, and opens upward. On its row it
// shows only symbols, numbers and keys; words appear only once it opens.

/// Whether the pointer is over the overlay. The panel never becomes key, where SwiftUI's own
/// hover tracking can't be relied on, so the host view follows the pointer and says so here.
@MainActor final class OverlayHover: ObservableObject {
    @Published var inside = false
}

/// The overlay's host view: it notices the pointer entering and leaving the panel whatever app
/// is in front.
final class OverlayHostingView<Content: View>: NSHostingView<Content> {
    var hover: OverlayHover?
    private var tracking: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); hover?.inside = true }
    override func mouseExited(with event: NSEvent) { super.mouseExited(with: event); hover?.inside = false }
}

/// The room the overlay's screen leaves, which the opened shapes take their size from. It is set
/// as the overlay appears on a screen. Until then, and in renders, it is a 13-inch MacBook's.
@MainActor final class OverlayRoom: ObservableObject {
    @Published var visible = CGSize(width: 1512, height: 890)
}
private struct OverlayRoomKey: EnvironmentKey { static let defaultValue = CGSize(width: 1512, height: 890) }
/// The corner radius of the shape the overlay is open in, for what sits near its corners to
/// follow (see `Corner.inner`). Nil on the closed capsule, whose controls are circles.
private struct OverlayOuterRadiusKey: EnvironmentKey { static let defaultValue: CGFloat? = nil }
extension EnvironmentValues {
    var overlayRoom: CGSize { get { self[OverlayRoomKey.self] } set { self[OverlayRoomKey.self] = newValue } }
    var overlayOuterRadius: CGFloat? { get { self[OverlayOuterRadiusKey.self] } set { self[OverlayOuterRadiusKey.self] = newValue } }
}

/// The overlay at its own size: the panel fits around it.
struct OverlayView: View {
    @EnvironmentObject var model: AppModel
    let meter: LevelMeter
    var body: some View {
        CapsuleOverlay(meter: meter)
            .fixedSize()
            .environment(\.lang, model.lang)
    }
}

/// What the panel holds: the overlay, which reports its size so the panel can fit around it.
struct OverlayRoot: View {
    @EnvironmentObject var model: AppModel
    let meter: LevelMeter
    @ObservedObject var room: OverlayRoom
    let resized: (CGSize) -> Void
    var body: some View {
        OverlayView(meter: meter)
            .environment(\.overlayRoom, room.visible)
            .onGeometryChange(for: CGSize.self, of: \.size) { resized($0) }
            // It keeps its bottom edge while the panel catches up with its size, and grows upward.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }
}

/// The overlay's own surface over other apps.
struct OverlaySurface<S: InsettableShape>: ViewModifier {
    let shape: S
    func body(content: Content) -> some View {
        content.background(Palette.surfaceOverlay, in: shape).overlay(shape.strokeBorder(Palette.borderStrong.opacity(0.45)))
    }
}

/// The overlay at the bottom: a capsule above the Dock with the red dot, the voice and the time
/// while you speak. Anything else is a symbol in the same capsule, and words open it upward.
struct CapsuleOverlay: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var hover: OverlayHover
    let meter: LevelMeter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.overlayRoom) private var room
    var body: some View {
        let t = model.lang
        let scene = OverlayScene.of(model.overlayFacts())
        let kind = Self.kind(of: scene)
        // The layout changes at once, to the shape's final size, so the panel is already as large as
        // it will be; the shape then grows out of the bottom, where the capsule was, in one movement.
        Group {
            if scene.isOpen { open(scene).accessibilityElement(children: .contain).accessibilityLabel("Verb") }
            else if !scene.isEmpty { closed(scene).compactAccessibility(model, t) }
            else { Color.clear.frame(width: 1, height: 1) }
        }
        .id(kind)
        .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.92, anchor: .bottom)))
        .animation(reduceMotion ? nil : .easeOut(duration: Motion.base), value: kind)
    }

    /// What is shown, as far as its shape goes: the capsule, or the line of words, the message or
    /// the box it opens into. A change of shape is one movement; the rest changes in place.
    private static func kind(of scene: OverlayScene) -> Int {
        switch scene.body {
        case .none: scene.isEmpty ? 0 : 1
        case .words: 2
        case .message: 3
        case .answer: 4
        }
    }

    private var recording: Bool { model.phase == .recording || model.phase == .authorizing }
    /// Stop shows under the pointer, and always without Accessibility, when Space and Escape can't finish.
    private var stopShown: Bool { hover.inside || model.keysCantFinish }
    /// The capsule's height, closed and on the row of the open overlay.
    static let height: CGFloat = 36

    @ViewBuilder private func closed(_ scene: OverlayScene) -> some View {
        if recording, scene.lead == .recording || scene.lead == .editing {
            row(scene, open: false)
        } else {
            HStack(spacing: Space.sm) {
                if scene.lead != nil { SceneLead(scene: scene, meter: meter) }
                TrailContent(trail: scene.trail)
            }
            .padding(.horizontal, scene.trail == .none ? 0 : 12)
            .frame(minWidth: Self.height + 8, minHeight: Self.height)
            .overlaySurface(Capsule())
        }
    }

    /// Open: one shape that grows upward, the words on top and the row at the bottom, still. A
    /// message with no row of its own is one line: the sentence, its action, and a way to close.
    private func open(_ scene: OverlayScene) -> some View {
        let box = scene.body == .answer
        let size = OverlayScreen.openSize(visible: room)
        return VStack(spacing: 0) {
            if scene.lead == nil {
                HStack(spacing: Space.sm) {
                    OverlayBody(body_: scene.body)
                    TrailContent(trail: scene.trail)
                }
                .padding(.leading, 20).padding(.trailing, scene.trail == .none ? 20 : 8)
                .frame(minHeight: Self.height + 12)
            } else {
                OverlayBody(body_: scene.body)
                    .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, Space.xs)
                    .frame(maxWidth: .infinity, maxHeight: box ? .infinity : nil, alignment: .topLeading)
                Group {
                    if recording, scene.lead == .recording || scene.lead == .editing, scene.body != .answer { row(scene, open: true) }
                    else {
                        HStack(spacing: Space.sm) {
                            SceneLead(scene: scene, meter: meter)
                            Spacer(minLength: 0)
                            TrailContent(trail: scene.trail)
                        }
                        .padding(.leading, 18).padding(.trailing, scene.trail == .none ? 18 : 8)
                    }
                }
                .frame(height: Self.height)
            }
        }
        .frame(width: size.width, height: box ? size.height : nil)
        .environment(\.overlayOuterRadius, Radius.xl)
        .overlaySurface(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
    }

    /// The row while you speak: the dot, the voice and the time, with Stop under the pointer.
    @ViewBuilder private func row(_ scene: OverlayScene, open: Bool) -> some View {
        let t = model.lang
        let countdown: Int? = { if case .countdown(let seconds) = scene.trail { return seconds }; return nil }()
        HStack(spacing: Space.sm) {
            if scene.lead != nil { SceneLead(scene: scene, meter: meter) }
            VoiceDotsView(meter: meter, color: Palette.textPrimary)
            if open { Spacer(minLength: 0) }
            if let countdown { CountdownRing(seconds: countdown) }
            else { Text(durationLabel(model.elapsed)).font(Typeface.text(TypeSize.body)).monospacedDigit().foregroundStyle(model.lastMinute ? Palette.warning : Palette.textPrimary) }
            if open || stopShown { OverlayControl(kind: .stop, label: t("Finish. Esc cancels.", "Termina. Esc annulla.")) { model.finish() } }
        }
        .padding(.leading, 14).padding(.trailing, open || stopShown ? 7 : 14)
        .frame(height: Self.height)
        .modifier(Surfaced(on: !open, shape: Capsule()))
    }
}

/// The overlay's own surface on a closed row; an open overlay draws one around everything.
private struct Surfaced<S: InsettableShape>: ViewModifier {
    let on: Bool
    let shape: S
    func body(content: Content) -> some View {
        if on { content.overlaySurface(shape) } else { content }
    }
}

extension View {
    /// The overlay's own surface over other apps: lighter than any card at night, with a firm
    /// edge, so it holds over a dark editor, a terminal, a video or a white page alike.
    func overlaySurface<S: InsettableShape>(_ shape: S) -> some View { modifier(OverlaySurface(shape: shape)) }
    /// One element for VoiceOver, which can finish and cancel although the buttons are hidden.
    func compactAccessibility(_ model: AppModel, _ t: Lang) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel("Verb, " + model.compactTitle(t))
            .accessibilityAction(named: t("Finish dictation", "Termina la dettatura")) { model.finish() }
            .accessibilityAction(named: t("Cancel dictation", "Annulla la dettatura")) { model.cancel() }
            .accessibilityAction(named: t("Restore the cancelled dictation", "Ripristina la dettatura annullata")) { model.restoreCancelled() }
    }
}

/// How the last dictation ended, as one mark.
struct OutcomeIcon: View {
    let outcome: Outcome
    /// Pasted as said, because the writing model failed or took too long: a tick, in the warning colour.
    var asSaid = false
    var body: some View { mark.accessibilityHidden(true) }
    /// The words beside it say the same; VoiceOver hears those.
    @ViewBuilder private var mark: some View {
        switch outcome {
        case .delivered: Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(asSaid ? Palette.warning : Palette.success)
        // Not pasted: the text waits as the last dictation, which is no success.
        case .copyOnly: Image(systemName: "exclamationmark.circle").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.warning)
        case .failed, .noWriter: Image(systemName: "exclamationmark.triangle").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.warning)
        case .cancelled: Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.textSecondary)
        case .empty: Image(systemName: "mic.slash").font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.textSecondary)
        case .hint: Image(systemName: "hand.point.up.left").font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.warning)
        case .learned: Image(systemName: "character.book.closed").font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.success)
        case .none: VerbMark(small: true).fill(Palette.accent).frame(width: 18, height: 13)
        }
    }
}

/// An arc of ink that turns while Verb works. SwiftUI draws it, so snapshots show it too.
struct InkSpinner: View {
    var size: CGFloat = 16
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: reduceMotion)) { timeline in
            let turn = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.9) / 0.9 * 360
            Circle().trim(from: 0.1, to: 0.72)
                .stroke(Palette.textPrimary, style: StrokeStyle(lineWidth: max(1.5, size / 9), lineCap: .round))
                .rotationEffect(.degrees(turn))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// While the writing model works, as in a voice edit or a transform: three drops of ink rise
/// one after the other, the last one red, the sign of waiting everyone knows. It is not the
/// transcription's spinner, so a longer wait reads as the model at work. With Reduce Motion the
/// drops stand still.
struct InkDrops: View {
    var width: CGFloat = 24
    var height: CGFloat = 14
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// One round of the three drops, in seconds.
    static let period = 1.1
    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: reduceMotion)) { timeline in
            let moment = reduceMotion ? 0.55 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in Self.draw(at: moment, in: &context, size: size) }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }

    static func draw(at moment: Double, in context: inout GraphicsContext, size: CGSize) {
        let radius = max(1.6, size.height * 0.12), gap = radius * 3.1
        for index in 0..<3 {
            // Each drop a little after the one before; it rises, then rests.
            var phase = (moment / period - Double(index) * 0.16).truncatingRemainder(dividingBy: 1)
            if phase < 0 { phase += 1 }
            let lift = CGFloat(max(0, sin(phase * 2 * .pi)))
            let center = CGPoint(x: size.width / 2 + CGFloat(index - 1) * gap, y: size.height / 2 + radius * 0.6 - lift * size.height * 0.24)
            let color = index == 2 ? Palette.accent : Palette.textPrimary
            context.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)), with: .color(color.opacity(0.35 + 0.65 * lift)))
        }
    }
}

/// Words with a band of ink passing through them, left to right, while the writing model works.
/// Otherwise, and with Reduce Motion, they are plain.
struct ShimmerText: View {
    let text: String
    let font: Font
    var shimmer = true
    var plain: Color = Palette.textPrimary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let period = 1.8
    /// Plain words for the snapshot renderer, whose off-screen windows would catch the band half-way.
    static var still = false
    var body: some View {
        if shimmer && !reduceMotion && !Self.still {
            TimelineView(.animation) { timeline in
                // The band starts before the first letter and leaves after the last.
                let at = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.period) / Self.period * 1.8 - 0.4
                Text(text).font(font).lineLimit(1)
                    .foregroundStyle(LinearGradient(colors: [Palette.textTertiary, Palette.textPrimary, Palette.textTertiary], startPoint: UnitPoint(x: at - 0.3, y: 0.5), endPoint: UnitPoint(x: at + 0.3, y: 0.5)))
            }
        } else {
            Text(text).font(font).foregroundStyle(plain).lineLimit(1)
        }
    }
}

extension AppModel {
    /// A cancelled dictation can still be written down, and the overlay offers it.
    var canRestore: Bool { phase == .idle && outcome == .cancelled && restorable != nil }
    /// A few words for the compact styles: what is happening, or how it ended.
    func compactTitle(_ t: Lang) -> String {
        switch phase {
        case .idle:
            switch outcome {
            case .delivered: return asSaid ? t("Pasted as said", "Incollata com’era") : t.count(latestText.split(whereSeparator: \.isWhitespace).count, "word", "words", "parola", "parole")
            case .copyOnly:
                // The reason first, as the note says it, then the way to paste it.
                let reason = t.message(status).components(separatedBy: " · ").first ?? t("Not pasted", "Non incollata")
                guard let paste = settings.keyOptions.pasteLast.map({ t.keys($0.label) }) else { return reason }
                return reason + " · " + t("\(paste) pastes it", "\(paste) la incolla")
            case .failed: return overlaySentence(.failed(retry: keptRecording && failedID != nil), t)
            case .noWriter(let problem, let wordsKept): return overlaySentence(.noWriter(problem, wordsKept: wordsKept), t)
            case .cancelled: return t("Cancelled", "Annullata")
            case .empty: return t("No speech", "Nessuna voce")
            case .hint, .learned: return t.message(status)
            case .none: return blockedSentence(t) ?? "Verb"
            }
        case .authorizing: return t("One moment", "Un attimo")
        default: return pressedWhileBusy ? t("Wait · still writing", "Aspetta · sto scrivendo") : phaseTitle(t)
        }
    }
}
