import AppKit
import SwiftUI
import VerbCore

// The overlay's pieces: the symbol for what is happening, what goes beside it (a time, a control),
// and what it says once it opens, drawn on the overlay's own surface at the bottom of the screen.

extension AppModel {
    /// What is going on, as the overlay reads it.
    func overlayFacts() -> OverlayFacts {
        var facts = OverlayFacts()
        switch phase {
        case .idle: facts.activity = .idle
        case .authorizing, .recording: facts.activity = .recording
        default: facts.activity = .working
        }
        facts.mode = activeMode == .command ? .edit : activeMode == .ask ? .request : .dictation
        let words = livePreview
        facts.words = settings.livePreview && phase == .recording && !(words.settled.isEmpty && words.tentative.isEmpty)
        facts.silenceLeft = phase == .recording ? silenceLeft : nil
        facts.writingBehind = writingBehind
        facts.answer = answer != nil || (activeMode == .ask && phase != .idle)
        facts.meeting = meetingFact
        facts.message = messageFact
        return facts
    }

    var meetingFact: OverlayFacts.Meeting {
        switch meeting {
        case .idle: .idle
        case .recording: .recording
        case .writing: .writing
        }
    }
    /// A meeting is being recorded or written down: the overlay stays in view.
    var meetingActive: Bool { meetingFact.staysInView }

    /// The sentence the overlay says now, if it has one. While you speak or Verb writes, only what
    /// is about that; once it is quiet, what you pressed the keys for, then how the last dictation ended.
    var messageFact: OverlayFacts.Message? {
        switch phase {
        case .authorizing, .recording: return cancelArmed ? .escapeAgain : nil
        case .idle: break
        default: return pressedWhileBusy ? .stillWriting : nil
        }
        if let reason = blockedPressed { return .blocked(reason) }
        if pendingSuggestion != nil { return .wordOffer }
        return messageSaid ? nil : endingMessage
    }

    /// How the last dictation or action ended, as a message; nil when the text in the field says it all.
    var endingMessage: OverlayFacts.Message? {
        switch outcome {
        case .none: nil
        case .delivered: asSaid ? .hint : nil
        case .copyOnly: .notPasted
        case .failed: .failed(retry: keptRecording && failedID != nil)
        case .noWriter(let problem, let wordsKept): .noWriter(problem, wordsKept: wordsKept)
        case .cancelled: canRestore ? .cancelled : nil
        case .empty: .nothingHeard
        case .hint, .learned: .hint
        }
    }

    /// What stops dictation, in one sentence, for the overlay and its notification.
    func blockedSentence(_ t: Lang) -> String? { blockedState.map { blockedSentence($0, t) } }
    func blockedSentence(_ reason: OverlayFacts.Blocked, _ t: Lang) -> String {
        switch reason {
        case .accessibility: return t("Keys off: Accessibility isn’t allowed", "Tasti spenti: Accessibilità non consentita")
        case .secureInput:
            guard let app = keysBlockedBy, !app.isEmpty else { return t("Another app is blocking the keys", "Un’altra app blocca i tasti") }
            return t("\(app) is blocking the keys", "\(app) blocca i tasti")
        case .microphone: return t("Verb can’t hear: allow the microphone", "Verb non sente: consenti il microfono")
        }
    }
    func openMicrophoneSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
    }

    /// The one sentence of a message.
    func overlaySentence(_ message: OverlayFacts.Message, _ t: Lang) -> String {
        switch message {
        case .escapeAgain: return t("Press Esc again to cancel", "Premi di nuovo Esc per annullare")
        case .stillWriting: return t("Still writing the last one · speak again in a moment", "Scrivo ancora la precedente · riprova tra un attimo")
        case .cancelled: return t("Dictation cancelled", "Dettatura annullata")
        // With nothing to retry, what failed: the status says it.
        case .failed(let retry):
            guard retry else { return t.message(status) }
            // With history off the recording is only held, and quitting removes it.
            if let failedID, unkept.contains(failedID) { return t("Didn’t work · retry before you quit Verb", "Non riuscita · riprova prima di chiudere Verb") }
            return t("Didn’t work · recording saved", "Non riuscita · registrazione salvata")
        case .blocked(let reason): return blockedSentence(reason, t)
        case .wordOffer:
            guard let entry = pendingSuggestion else { return "" }
            return t("Add “\(entry.word)” to the dictionary?", "Aggiungo “\(entry.word)” al dizionario?")
        case .nothingHeard:
            if startedByVoice { let name = settings.voiceOptions.spokenName; return t("No speech heard. Say “Hey \(name)”, then speak.", "Nessuna voce sentita. Di’ “Ehi \(name)”, poi parla.") }
            return t("No speech heard", "Nessuna voce sentita")
        case .notPasted:
            // ⌃ ⌘ V is written as ⌃⌘V; a key with a name, such as Page Up, keeps its spaces.
            let keys = settings.keyOptions.pasteLast.map { binding in binding.label.split(separator: " ").allSatisfy { $0.count == 1 } ? binding.label.replacingOccurrences(of: " ", with: "") : t.keys(binding.label) }
            if status == TextInserter.keptNoField {
                guard let keys else { return t("No text field", "Nessun campo di testo") }
                return t("No text field. \(keys) pastes it.", "Nessun campo. \(keys) per incollare.")
            }
            // The reason first, as the note says it, then the way to paste it.
            let reason = t.message(status).components(separatedBy: " · ").first ?? t("Not pasted", "Non incollata")
            guard let keys else { return reason }
            return reason + " · " + t("\(keys) pastes it", "\(keys) la incolla")
        case .noWriter(let problem, let wordsKept): return t.message(problem.sentence) + (wordsKept ? t(" · your words are kept", " · le parole sono salve") : "")
        case .hint:
            if outcome == .delivered, asSaid { return t("Pasted as said: the writing model didn’t answer", "Incollata com’era: il modello di scrittura non ha risposto") }
            return t.message(status)
        }
    }
    /// Words of the action button of a message.
    func overlayActionTitle(_ action: OverlayFacts.Message.Action, _ t: Lang) -> String {
        switch action {
        case .restore: return t("Restore", "Ripristina")
        case .retry: return t("Retry", "Riprova")
        case .openSettings: return t("Open Settings", "Apri Impostazioni")
        case .addWord: return t("Add", "Aggiungi")
        case .openModels: return t("Open Models", "Apri Modelli")
        }
    }
    func runOverlayAction(_ action: OverlayFacts.Message.Action) {
        switch action {
        case .restore: restoreCancelled()
        case .retry: retryFailed()
        case .openSettings: if blockedPressed == .microphone { openMicrophoneSettings() } else { requestAccessibility() }
        case .addWord: if let entry = pendingSuggestion { acceptSuggestion(entry) }
        case .openModels: page = .models; showWindow?(); outcome = .none; flashOutcome?()
        }
    }

    /// × on the overlay, or Escape on its box: whatever it shows goes.
    func dismissOverlay() {
        if answer != nil {
            // Closed while a request is still on its way: it is cancelled with its box.
            if writingRequest { cancel() }
            closeAnswer(); return
        }
        if blockedPressed != nil { blockedPressed = nil; flashOutcome?(); return }
        if let entry = pendingSuggestion { dismissSuggestion(entry); return }
        if canRestore { declineRestore(); return }
        outcome = .none; flashOutcome?()
    }
}

/// The colours of the overlay, on its own surface.
struct OverlayInk {
    let primary: Color, secondary: Color, tertiary: Color, accent: Color, fill: Color
    static let standard = OverlayInk(primary: Palette.textPrimary, secondary: Palette.textSecondary, tertiary: Palette.textTertiary, accent: Palette.accent, fill: Palette.fillHover)
}

// MARK: - The voice

extension LevelMeter {
    /// The moment to draw the voice of now: the clock itself, or the held moment in snapshots.
    func live(_ date: Date) -> Double { frozen.map { $0 - Self.delay } ?? date.timeIntervalSinceReferenceDate }
    /// The level of the last moments, averaged over a few hundredths of a second so the steps
    /// between deliveries of audio don't show.
    func recent(at time: Double) -> Double { Double(level(at: time) + level(at: time - 0.04) + level(at: time - 0.08)) / 3 }
}

/// The voice as four dots that stretch with it. With Reduce Motion they keep their height and
/// follow only the loudness.
struct VoiceDotsView: View {
    let meter: LevelMeter
    var color: Color
    var scale: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: reduceMotion && meter.frozen == nil)) { timeline in
            let time = meter.live(timeline.date)
            let heights = VoiceDots.heights(level: meter.recent(at: time), time: reduceMotion ? 0 : time)
            HStack(spacing: 4 * scale) {
                ForEach(0..<VoiceDots.count, id: \.self) { index in
                    Capsule().fill(color).frame(width: 5 * scale, height: heights[index] * scale)
                }
            }
            .frame(height: 20 * scale)
        }
        .accessibilityHidden(true)
    }
}

/// The red dot of a live microphone, breathing with the voice of this moment.
struct BreathingDot: View {
    let meter: LevelMeter
    var color: Color
    var size: CGFloat = 9
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: reduceMotion && meter.frozen == nil)) { timeline in
            let level = reduceMotion ? 0.3 : meter.recent(at: meter.live(timeline.date))
            ZStack {
                Circle().fill(color.opacity(0.22)).frame(width: size, height: size).scaleEffect(1.4 + level * 1.4)
                Circle().fill(color).frame(width: size, height: size)
            }
        }
        .frame(width: size * 2.2, height: size * 2.2)
        .accessibilityHidden(true)
    }
}

// MARK: - Symbols, keys and controls

/// The symbol for what is happening, first in the capsule.
struct LeadSymbol: View {
    let lead: OverlayScene.Lead
    let meter: LevelMeter
    var body: some View {
        let ink = OverlayInk.standard
        Group {
            switch lead {
            case .answer: VerbMark(small: true).fill(ink.accent).frame(width: 16, height: 12)
            case .recording: BreathingDot(meter: meter, color: ink.accent)
            case .editing: symbol("pencil", ink.accent)
            case .working: InkDrops(width: 22, height: 14)
            case .meeting:
                symbol("person.2", ink.primary).overlay(alignment: .topTrailing) { Circle().fill(ink.accent).frame(width: 7, height: 7).offset(x: 4, y: -2) }
            case .writingNotes: symbol("doc.text", ink.primary)
            }
        }
        .accessibilityHidden(true)
    }
    private func symbol(_ name: String, _ color: Color) -> some View {
        Image(systemName: name).font(.system(size: 13, weight: .medium)).foregroundStyle(color)
    }
}

/// The symbol of a scene, with the mark that says the dictation before this one is still being written.
struct SceneLead: View {
    let scene: OverlayScene
    let meter: LevelMeter
    @Environment(\.lang) private var t
    var body: some View {
        if let lead = scene.lead {
            HStack(spacing: Space.xs) {
                LeadSymbol(lead: lead, meter: meter)
                if scene.behind {
                    InkDrops(width: 16, height: 10).help(t("Still writing the last dictation", "Sto ancora scrivendo la dettatura precedente"))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(scene.behind ? t("Recording. The last dictation is still being written.", "In registrazione. La dettatura precedente è ancora in scrittura.") : "")
        }
    }
}

/// A key drawn as a keycap, in the overlay's ink.
struct OverlayKeycap: View {
    let label: String
    var body: some View {
        let ink = OverlayInk.standard
        Text(label).font(Typeface.text(TypeSize.caption, .semibold)).foregroundStyle(ink.secondary).lineLimit(1).fixedSize()
            .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18)
            .overlay(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous).strokeBorder(ink.secondary.opacity(0.45), lineWidth: 1))
    }
}

/// Keys as keycaps, one each: "⌃", "⌘", "C".
struct OverlayKeys: View {
    let binding: KeyBinding
    @Environment(\.lang) private var t
    var body: some View {
        HStack(spacing: 3) { ForEach(Array(binding.parts.enumerated()), id: \.offset) { OverlayKeycap(label: t.keys($0.element)) } }
    }
}

/// The small round buttons: a square to finish, a cross to close.
struct OverlayControl: View {
    enum Kind { case stop, close }
    let kind: Kind
    var size: CGFloat = 22
    let label: String
    let action: () -> Void
    @Environment(\.overlayOuterRadius) private var outer
    /// A circle in the closed capsule. In the open overlay, a rounded square that shares its
    /// corner's centre: 8 pt of the row's padding and 4 of its own from the edge.
    private var shape: AnyShape {
        outer.map { AnyShape(RoundedRectangle(cornerRadius: Corner.inner(outer: $0, padding: 12), style: .continuous)) } ?? AnyShape(Circle())
    }
    var body: some View {
        let ink = OverlayInk.standard
        Button(action: action) {
            ZStack {
                shape.fill(kind == .stop ? ink.primary.opacity(0.16) : ink.fill)
                if kind == .stop { RoundedRectangle(cornerRadius: 2, style: .continuous).fill(ink.primary).frame(width: size * 0.36, height: size * 0.36) }
                else { Image(systemName: "xmark").font(.system(size: size * 0.38, weight: .bold)).foregroundStyle(ink.secondary) }
            }
            .frame(width: size, height: size)
            .padding(4).contentShape(Rectangle())
        }
        .buttonStyle(PlainPressStyle())
        .help(label).accessibilityLabel(label)
    }
}

/// The last seconds of a hands-free dictation, counted down in a ring.
struct CountdownRing: View {
    let seconds: Int
    var body: some View {
        ZStack {
            Circle().stroke(Palette.warning.opacity(0.3), lineWidth: 2)
            Circle().trim(from: 0, to: CGFloat(seconds) / 3).stroke(Palette.warning, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
            Text("\(seconds)").font(Typeface.text(10, .bold)).monospacedDigit().foregroundStyle(Palette.warning)
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }
}

/// What goes on the right: numbers and controls, never words.
struct TrailContent: View {
    @EnvironmentObject var model: AppModel
    let trail: OverlayScene.Trail
    var body: some View {
        let t = model.lang, ink = OverlayInk.standard
        switch trail {
        case .none: EmptyView()
        case .stop:
            HStack(spacing: Space.sm) {
                Text(model.recordingClock).font(Typeface.text(TypeSize.body)).monospacedDigit().foregroundStyle(model.lastMinute ? Palette.warning : ink.primary)
                OverlayControl(kind: .stop, label: t("Finish. Esc cancels.", "Termina. Esc annulla.")) { model.finish() }
            }
        case .time:
            if case .recording(let start) = model.meeting {
                TimelineView(.periodic(from: start, by: 1)) { context in
                    Text(durationLabel(context.date.timeIntervalSince(start))).font(Typeface.text(TypeSize.body)).monospacedDigit().foregroundStyle(ink.primary)
                }
            }
        case .countdown(let seconds):
            HStack(spacing: Space.sm) {
                CountdownRing(seconds: seconds)
                OverlayControl(kind: .stop, label: t("Finish. Esc cancels.", "Termina. Esc annulla.")) { model.finish() }
            }
        case .close:
            HStack(spacing: 2) {
                if model.answer != nil, model.answerArmed { OverlayKeycap(label: "esc").accessibilityHidden(true) }
                OverlayControl(kind: .close, label: t("Close", "Chiudi")) { model.dismissOverlay() }
            }
        }
    }
}

/// A button on the open overlay: filled for the main action, quieter for the others.
struct OverlayButton: View {
    let title: String
    var primary = false
    var symbol: String?
    /// The key that presses it now.
    var key: String?
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let ink = OverlayInk.standard
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.system(size: 11, weight: .bold)) }
                Text(title).font(Typeface.text(TypeSize.footnote, .semibold))
                if let key { Text(key).font(Typeface.text(TypeSize.caption, .semibold)).opacity(0.7).accessibilityHidden(true) }
            }
            .foregroundStyle(primary ? Palette.surfaceOverlay : ink.primary)
            .padding(.horizontal, 12).frame(height: 26)
            .background(primary ? ink.primary : ink.fill, in: Capsule())
            .fixedSize()
            .frame(minHeight: 30).contentShape(Rectangle())
        }
        .buttonStyle(PlainPressStyle())
    }
}

// MARK: - What it says, open

/// What the overlay says once it opens, above the capsule's row.
struct OverlayBody: View {
    @EnvironmentObject var model: AppModel
    let body_: OverlayScene.Body
    @Environment(\.accessibilityDifferentiateWithoutColor) private var withoutColor
    var body: some View {
        let t = model.lang, ink = OverlayInk.standard
        switch body_ {
        case .none: EmptyView()
        case .words(let edit):
            VStack(alignment: .leading, spacing: 4) {
                if edit { caption(t("Edit", "Modifica"), ink) }
                spoken(ink)
            }
        case .message(let message): MessageLine(message: message)
        case .answer: AnswerBoxBody()
        }
    }
    /// The words as they are heard: the settled ones in ink, the rest lighter.
    private func spoken(_ ink: OverlayInk) -> some View {
        let words = model.livePreview
        return Text(LivePreviewText.text(settled: words.settled, tentative: words.tentative, limit: 120, marked: withoutColor, ink: ink.primary, pencil: ink.secondary))
            .font(Typeface.text(TypeSize.body)).lineSpacing(leading(TypeSize.body, Leading.ui))
            .lineLimit(2).truncationMode(.head).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel([words.settled, words.tentative].filter { !$0.isEmpty }.joined(separator: " "))
            .accessibilityAddTraits(.updatesFrequently)
    }
    private func caption(_ text: String, _ ink: OverlayInk) -> some View {
        Text(text.uppercased()).font(Typeface.text(TypeSize.caption, .semibold)).tracking(0.6).foregroundStyle(ink.accent)
    }
}

/// The words of the live preview, the settled part in ink and the part still being heard lighter.
enum LivePreviewText {
    /// The last words only, so the newest are always in view: an early part that no longer
    /// fits gives way to an ellipsis, at a word boundary. `marked` sets the words still being
    /// heard in italic too, for Differentiate Without Colour.
    static func text(settled: String, tentative: String, limit: Int = 130, marked: Bool = false, ink: Color = Palette.textPrimary, pencil: Color = Palette.textTertiary) -> AttributedString {
        let gap = settled.isEmpty || tentative.isEmpty ? "" : " "
        var head = settled + gap, tail = tentative
        let excess = head.count + tail.count - limit
        if excess > 0 {
            if excess < head.count { head = String(head.dropFirst(excess)) } else { tail = String(tail.dropFirst(excess - head.count)); head = "" }
            if head.isEmpty { tail = "… " + tail.drop { !$0.isWhitespace }.drop { $0.isWhitespace } }
            else { head = "… " + head.drop { !$0.isWhitespace }.drop { $0.isWhitespace } }
        }
        let inkColor = ink, pencilColor = pencil
        var settledPart = AttributedString(head)
        settledPart.foregroundColor = inkColor
        var heard = AttributedString(tail)
        heard.foregroundColor = pencilColor
        if marked { heard.font = Typeface.text(TypeSize.body).italic() }
        settledPart.append(heard)
        return settledPart
    }
}

/// The one template for what Verb has to say: a symbol, one sentence, and at most one action.
struct MessageLine: View {
    @EnvironmentObject var model: AppModel
    let message: OverlayFacts.Message
    var body: some View {
        let t = model.lang, ink = OverlayInk.standard
        HStack(spacing: Space.sm) {
            if let symbol = Self.symbol(message) { Image(systemName: symbol.name).font(.system(size: 13, weight: .medium)).foregroundStyle(symbol.color).accessibilityHidden(true) }
            Text(model.overlaySentence(message, t)).font(Typeface.text(TypeSize.body)).foregroundStyle(ink.primary)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Space.sm)
            if let action = message.action { OverlayButton(title: model.overlayActionTitle(action, t), primary: true) { model.runOverlayAction(action) } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
    /// A symbol for what the sentence is about; the two that speak over a recording have none.
    private static func symbol(_ message: OverlayFacts.Message) -> (name: String, color: Color)? {
        switch message {
        case .cancelled: ("xmark.circle", Palette.textSecondary)
        case .notPasted: ("exclamationmark.circle", Palette.warning)
        case .failed: ("exclamationmark.triangle", Palette.warning)
        case .blocked(let reason): (reason == .secureInput ? "lock.fill" : "exclamationmark.triangle", Palette.warning)
        case .nothingHeard: ("mic.slash", Palette.textSecondary)
        case .wordOffer: ("character.book.closed", Palette.textPrimary)
        case .hint: ("hand.point.up.left", Palette.warning)
        case .noWriter: ("square.stack.3d.up", Palette.warning)
        case .escapeAgain, .stillWriting: nil
        }
    }
}

/// A question and its answer: the words as you ask, the wait, then the answer, with the
/// questions before it while the box stays open.
struct AnswerBoxBody: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let t = model.lang, ink = OverlayInk.standard
        VStack(alignment: .leading, spacing: Space.sm) {
            if model.phase == .recording || model.phase == .authorizing {
                Text(t("Question", "Domanda").uppercased()).font(Typeface.text(TypeSize.caption, .semibold)).tracking(0.6).foregroundStyle(ink.accent)
                let words = model.livePreview
                Text(LivePreviewText.text(settled: words.settled, tentative: words.tentative, limit: 200, ink: ink.primary, pencil: ink.secondary))
                    .font(Typeface.text(TypeSize.callout)).frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
                HStack {
                    Text(t("Let go to ask", "Rilascia per chiedere")).font(Typeface.text(TypeSize.caption)).foregroundStyle(ink.tertiary)
                    Spacer()
                    HStack(spacing: 5) { OverlayKeycap(label: "esc"); Text(t("cancels", "annulla")).font(Typeface.text(TypeSize.caption)).foregroundStyle(ink.tertiary) }
                }
            } else if let card = model.answer {
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(alignment: .leading, spacing: Space.sm) {
                            ForEach(Array(model.conversation.dropLast(card.streaming || card.text.isEmpty ? 0 : 1).enumerated()), id: \.offset) { _, turn in
                                question(turn.question, ink)
                                Text(AnswerText.rendered(turn.answer)).font(Typeface.text(TypeSize.body)).foregroundStyle(ink.secondary).lineLimit(2)
                            }
                            question(card.request, ink)
                            if let problem = card.problem {
                                Text(t.message(problem)).font(Typeface.text(TypeSize.body)).foregroundStyle(ink.primary).fixedSize(horizontal: false, vertical: true)
                            }
                            ForEach(Array(card.files.enumerated()), id: \.offset) { index, url in FileRow(url: url, first: index == 0) }
                            if card.streaming && card.text.isEmpty {
                                HStack(spacing: Space.sm) { InkDrops(width: 22, height: 14); Text(t("Thinking…", "Ci penso…")).font(Typeface.text(TypeSize.body).italic()).foregroundStyle(ink.secondary) }
                            } else if !card.text.isEmpty {
                                Text(AnswerText.rendered(card.text)).font(Typeface.text(TypeSize.body)).lineSpacing(leading(TypeSize.body, Leading.reading)).foregroundStyle(ink.primary)
                                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                            }
                            Color.clear.frame(height: 1).id("end")
                        }
                    }
                    .onChange(of: card.text) { reader.scrollTo("end", anchor: .bottom) }
                }
                if !card.streaming, !card.text.isEmpty || !card.files.isEmpty {
                    HStack(spacing: Space.sm) {
                        // The main button is what Return does, and says so while Return is Verb's.
                        let key = model.answerArmed ? "⏎" : nil
                        switch card.onReturn {
                        case .openFile: OverlayButton(title: t("Open", "Apri"), primary: true, key: key) { model.useAnswer() }
                        case .insert: OverlayButton(title: t("Insert", "Inserisci"), primary: true, key: key) { model.useAnswer() }
                        case .copy: OverlayButton(title: t("Copy", "Copia"), primary: true, key: key) { model.copyAnswer() }
                        case .close: EmptyView()
                        }
                        if card.onReturn != .copy, !card.text.isEmpty { OverlayButton(title: t("Copy", "Copia")) { model.copyAnswer() } }
                        Spacer(minLength: Space.sm)
                        if let ask = model.settings.keyOptions.ask {
                            HStack(spacing: 5) {
                                Text(t("hold", "tieni")).font(Typeface.text(TypeSize.caption)).foregroundStyle(ink.tertiary)
                                OverlayKeys(binding: ask)
                                Text(t("to go on", "per continuare")).font(Typeface.text(TypeSize.caption)).foregroundStyle(ink.tertiary)
                            }
                        }
                    }
                }
            } else {
                // Still writing the question down.
                let words = model.livePreview
                question([words.settled, words.tentative].filter { !$0.isEmpty }.joined(separator: " "), ink)
                HStack(spacing: Space.sm) { InkDrops(width: 22, height: 14); Text(t("Thinking…", "Ci penso…")).font(Typeface.text(TypeSize.body).italic()).foregroundStyle(ink.secondary) }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(t("Verb’s answer", "La risposta di Verb"))
    }
    private func question(_ text: String, _ ink: OverlayInk) -> some View {
        Text(text).font(Typeface.text(TypeSize.caption)).foregroundStyle(ink.secondary).lineLimit(2)
    }
}

enum AnswerText {
    /// Bold, italic, code and web links as they read; list marks stay as written.
    static func rendered(_ markdown: String) -> AttributedString { AnswerLinks.rendered(markdown) }
}

/// A file found by a request: its icon, name and folder; a click opens it.
private struct FileRow: View {
    let url: URL
    let first: Bool
    @State private var hovering = false
    var body: some View {
        let ink = OverlayInk.standard
        Button { AppModel.openFound(url) } label: {
            HStack(spacing: Space.sm) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 20, height: 20).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(url.lastPathComponent).font(Typeface.text(TypeSize.body, first ? .semibold : .regular)).foregroundStyle(ink.primary).lineLimit(1)
                    Text(url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~")).font(Typeface.text(TypeSize.caption)).foregroundStyle(ink.tertiary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.sm).padding(.vertical, 5)
            .background(hovering ? ink.fill : .clear, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainPressStyle())
        .onPointerOver { hovering = $0 }
    }
}

