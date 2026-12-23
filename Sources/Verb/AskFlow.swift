import AppKit
import VerbCore
import VerbEngine

// The request keys: every request. A few are actions Verb does on this Mac without a model (open
// an app or a site, find files, search the web, add a word to the dictionary, remember something,
// take a note, record a meeting); the rest go to the writing model, which writes the text asked
// for where the cursor is, or answers in the box.

extension AppModel {
    func ask(_ spoken: String, record: inout DictationRecord, target: TextTarget?, selected: String?, settings snapshot: Settings, library words: Library, started: Date, retrying: Bool) async throws {
        record.rawText = spoken
        rewrite = .ask
        // "Nuova domanda" starts the conversation over; what follows it is the request.
        var request = spoken
        if let rest = Assistant.afterNewQuestion(spoken) {
            memory.turns = []; conversation = []
            guard !rest.isEmpty || retrying else { try discard(record); status = "Ask your new question."; outcome = .hint; return }
            request = rest
        }
        func done(_ text: String, delivery: String, outcome result: Outcome, status message: String) throws {
            record.text = text; record.status = .completed; record.delivery = delivery; record.processingSeconds = Date().timeIntervalSince(started)
            status = message; outcome = result
            try keepAsk(&record, settings: snapshot)
        }
        func add(_ word: String) throws {
            var updated = library
            let added = LibraryTransfer.merge([VocabularyEntry(word: word)], into: &updated.vocabulary, snippets: updated.snippets).added
            if added > 0 { library = updated }
            try done(word, delivery: MacAction.addedWord, outcome: .learned, status: added > 0 ? "“\(word)” is in the dictionary." : "“\(word)” was already in the dictionary.")
        }
        // A retry from History only ever asks the writing model: what would act on the Mac stays as words, and nothing is dropped.
        if retrying, !Assistant.isForWriter(spoken) || opensSomething(request) {
            record.text = request; record.status = .failed; record.error = "Say it again to do it: Verb doesn’t repeat actions from History."
            status = record.error ?? ""; outcome = .hint
            try finalizeStorage(&record, settings: snapshot)
            return
        }
        switch Assistant.intent(of: request) {
        case .addWord(let word):
            try add(word)
            return
        case .addSelection:
            guard let word = Assistant.word(fromSelection: try await selection(of: target, read: selected).found.selected) else {
                try discard(record); status = "Select the word first: four words at most."; outcome = .hint; return
            }
            try add(word)
            return
        case .remember(let fact):
            let before = settings.personalInstructions
            settings.personalInstructions = before.isEmpty ? fact : before + "\n" + fact
            try done(fact, delivery: MacAction.remembered, outcome: .learned, status: "Verb will remember it. It’s in Settings → Styles.")
            return
        case .openApp(let name):
            if let url = AppFinder.find(name) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
                let app = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
                try done(app, delivery: MacAction.opened + app, outcome: .delivered, status: "Opened \(app)")
                return
            }
            if let site = site(named: name), let host = site.hosts.first, let url = URL(string: "https://" + host) {
                NSWorkspace.shared.open(url)
                try done(site.name, delivery: MacAction.opened + site.name, outcome: .delivered, status: "Opened \(site.name)")
                return
            }
            // No app by that name: a request after all.
        case .openSite(let url):
            NSWorkspace.shared.open(url)
            let host = url.host ?? url.absoluteString
            try done(host, delivery: MacAction.opened + host, outcome: .delivered, status: "Opened \(host)")
            return
        case .webSearch(let query):
            var components = URLComponents(string: "https://www.google.com/search")
            components?.queryItems = [URLQueryItem(name: "q", value: query)]
            if let url = components?.url { NSWorkspace.shared.open(url) }
            try done(query, delivery: MacAction.searched, outcome: .delivered, status: "Searching the web for “\(query)”")
            return
        case .findFiles(let query):
            setPhase(.polishing)
            let files = await FileSearch.find(query)
            try Task.checkCancellation()
            answerTarget = nil
            showAnswer(AnswerCard(request: request, files: files, problem: files.isEmpty ? "No file matches “\(query)”." : nil))
            try done(files.map(\.lastPathComponent).joined(separator: "\n"), delivery: files.isEmpty ? MacAction.noFiles : MacAction.files, outcome: files.isEmpty ? .hint : .delivered,
                     status: files.isEmpty ? "No file matches “\(query)”." : "Files found: \(files.count)")
            return
        case .newNote:
            toggleNotepad?(); newNote()
            try done(request, delivery: MacAction.note, outcome: .delivered, status: "New note")
            return
        case .startMeeting:
            if let reason = startMeeting() {
                record.text = request; record.status = .failed; record.error = reason; record.delivery = MacAction.meetingNotStarted
                status = reason; outcome = .hint
                try keepAsk(&record, settings: snapshot)
                return
            }
            try done(request, delivery: MacAction.meetingStarted, outcome: .delivered, status: "Recording the meeting")
            return
        case .stopMeeting:
            if let reason = MeetingStart.stopRefusal(meeting: meetingFact) {
                record.text = request; record.status = .failed; record.error = reason; record.delivery = MacAction.meetingNotStopped
                status = reason; outcome = .hint
                try keepAsk(&record, settings: snapshot)
                return
            }
            stopMeeting()
            try done(request, delivery: MacAction.meetingStopped, outcome: .delivered, status: "Writing the meeting notes")
            return
        case .ask: break
        }
        try await answerWithModel(request, record: &record, target: target, selected: selected, settings: snapshot, library: words, started: started)
    }

    private func site(named name: String) -> Site? {
        Places.sites.first { TextRules.canonical($0.name).lowercased() == TextRules.canonical(name).lowercased() }
    }
    private func opensSomething(_ request: String) -> Bool {
        guard case .openApp(let name) = Assistant.intent(of: request) else { return false }
        return AppFinder.find(name) != nil || site(named: name) != nil
    }

    /// The selected text, read at key down or, where an app hides it, by copying it. `late` is the watch
    /// over a copy the app hadn't made in time: true if there may have been a selection after all.
    private func selection(of target: TextTarget?, read: String?) async throws -> (found: CopiedSelection, late: Task<Bool, Never>?) {
        if let read, !read.isEmpty { return (.text(read), nil) }
        let length = target?.range?.length
        guard let target, selectionKind(of: target) == .unknown else { return (CopiedSelection.nothing.given(selectionLength: length), nil) }
        let copied = try await inserter.copySelection(for: target)
        return (copied.given(selectionLength: length), inserter.lateCopy)
    }

    /// What is selected where the keys went down, as the edit keys read it.
    func selectionKind(of target: TextTarget?) -> KeyRole.Selection {
        KeyRole.selection(text: target?.selection ?? "", cursorOnly: target?.range.map { $0.length == 0 } ?? false,
                          canEdit: target != nil && target?.verdict != InsertionPolicy.Verdict.none || ownEditor != nil)
    }

    /// A question or a text to write, for the writing model. A text to write goes where the
    /// cursor is, as a dictation does; an answer appears in the card as it comes.
    private func answerWithModel(_ request: String, record: inout DictationRecord, target: TextTarget?, selected: String?, settings snapshot: Settings, library words: Library, started: Date) async throws {
        let site = sessionSite
        // What is selected is the subject of the request, read as the edit keys read it, by copying it where an app hides it.
        // It goes to any writer: choosing the keys with text selected is the choice to send it. It stays out of History.
        let (found, late) = try await selection(of: target, read: selected), selection = found.selected
        record.noteSelection(selection)
        let selectionWords = selection.split(whereSeparator: \.isWhitespace).count
        if selectionWords > 0 { RunLog.mark(record.id, "selection read", "\(selectionWords) words") }
        // Kept as a request that failed, with its words and recording, as when the model itself fails. Checked
        // once the selection is noted: without it, Retry would ask about nothing.
        if let problem = writerProblem(snapshot) { throw NoWriter(problem: problem) }
        // The answer never replaces a selection: it stays in the box, to copy, and so it does where
        // there may be one, as when an editor copies a line that may be only the cursor's.
        let field = (target.map { $0.verdict != .none && !$0.secure } ?? false) && found.isSurelyEmpty
        let delivery = Assistant.delivery(of: request, field: field, autoInsert: snapshot.autoInsert, bundleID: target?.bundleID ?? "")
        // What is on screen stays on this Mac: only a model on this Mac reads it.
        let local = snapshot.writingStaysOnMac
        let near = local ? target.flatMap { FieldContext.nearbyText($0) } : nil
        let screen = local && snapshot.askReadsScreen ? target.flatMap { ScreenText.read(pid: $0.pid) } : nil
        let choice = snapshot.styleChoice(for: record.bundleID, site: site)
        let style = choice.style == .custom ? snapshot.stylePrompt(for: record.bundleID, site: site) : choice.style == .verbatim ? nil : choice.style.detail
        let place = target.map { site?.name ?? $0.appName }
        // A question asked with the box open, or soon after it closed, follows on from the ones before it.
        let earlier = memory.earlier(boxOpen: answer != nil, now: Date())
        // The answer shown in the box may look things up on the web with Claude Code; a draft written at the cursor never does.
        let search = !delivery.writes && HarnessPolicy.answersMaySearch(snapshot)
        let system = Assistant.systemPrompt(personal: snapshot.personalInstructions, place: delivery.writes ? place : nil, style: delivery.writes ? style : nil, hasContext: near != nil || screen != nil, conversation: !earlier.isEmpty, hasSelection: selectionWords > 0, search: search)
        let user = Assistant.userMessage(request: request, near: near, screen: screen, earlier: earlier, selection: selection, selectionLimit: RewriteBudget.maxWords(snapshot.cleanupProvider))
        setPhase(.polishing)
        RunLog.mark(record.id, "writing model start", snapshot.writerDescription)
        if snapshot.cleanupProvider == .local { try await writer.start() }
        // A draft whose selection came late waits in the box, as one with any unsure selection does.
        var draft: String?
        if delivery.atCursor, let target {
            let text = try await client.ask(system: system, user: user, settings: snapshot.limitingRemote(to: self.settings), key: Secrets.read("cleanup"), stillAllowed: remoteStillAllowed, trace: RunLog.tracer(record.id))
            RunLog.mark(record.id, "writing model end", "answered")
            try Task.checkCancellation()
            // An app's late copy, or a watch you stopped, leaves it possible that something was selected. Waited
            // for here, while Escape is still Verb's, and before the paste takes the clipboard.
            let came = await late?.value == true
            try Task.checkCancellation()
            if !came {
                let shaped = choice.style == .lowercase ? TextRules.chatCase(text, keep: Set(words.vocabulary.map(\.word)).union(AppModel.properNames(in: text))) : text
                let paste = pasteForm(shaped, bundleID: target.bundleID, site: site, settings: snapshot)
                latestText = paste.text; latestOriginal = request
                setPhase(.inserting)
                record.delivery = try await inserter.insert(paste.text, html: paste.html, target: target, late: { [weak self] in self?.status = "Paste sent to \(target.appName)" })
                notePaste(paste.text, delivery: record.delivery, target: target)
                record.text = paste.text; record.status = .completed; record.processingSeconds = Date().timeIntervalSince(started)
                status = record.delivery; outcome = Outcome.of(delivery: record.delivery)
                try keepAsk(&record, settings: snapshot)
                if snapshot.soundFeedback, outcome == .delivered { NSSound(named: "Pop")?.play() }
                return
            }
            draft = text
        }
        // A box closed while the model was starting stays closed.
        try Task.checkCancellation()
        let canInsert = delivery.canInsert && draft == nil
        answerTarget = canInsert ? target : nil
        showAnswer(AnswerCard(request: request, streaming: true, canInsert: canInsert))
        let card = answer?.id
        let text: String
        if let draft { text = draft }
        else {
            text = try await client.ask(system: system, user: user, settings: snapshot.limitingRemote(to: self.settings), key: Secrets.read("cleanup"), search: search, stillAllowed: remoteStillAllowed, trace: RunLog.tracer(record.id), partial: { [weak self] so in
                Task { @MainActor in if let self, self.answer?.id == card { self.answer?.text = so } }
            })
            RunLog.mark(record.id, "writing model end", "answered")
        }
        // Nor does an answer offer Insert where there may have been a selection: known before Return is armed.
        let came = await late?.value == true
        try Task.checkCancellation()
        if answer?.id == card {
            if came { answer?.canInsert = false; answerTarget = nil }
            answer?.text = text; answer?.streaming = false; answerArmed = cardKeys.mayArm
        }
        let turn = Assistant.Turn(question: request, answer: text)
        conversation.append(turn); memory.add(turn)
        latestText = text; latestOriginal = request
        record.text = text; record.status = .completed; record.delivery = "Answered"; record.processingSeconds = Date().timeIntervalSince(started)
        status = "Answered"; outcome = .delivered
        try keepAsk(&record, settings: snapshot)
    }

    /// A request is kept in History like a voice edit, without its recording when audio isn't kept.
    private func keepAsk(_ record: inout DictationRecord, settings snapshot: Settings) throws {
        if snapshot.retention == .none || !snapshot.keepAudio, let name = record.audioName, let url = paths.audioURL(name) { try? FileManager.default.removeItem(at: url); record.audioName = nil }
        if snapshot.retention != .none { try store.save(record) }
        // With history off, a request that failed and was then answered by Retry waits no longer.
        unkept.remove(record.id)
        reloadHistory()
    }

    /// Text with Markdown as the app takes it: formatted where formatting is kept, as plain words
    /// in a chat, as written in an editor. The HTML is for apps that read it.
    func pasteForm(_ text: String, bundleID: String, site: Site?, settings snapshot: Settings) -> (text: String, html: String?) {
        guard snapshot.formatForApp, RichText.hasFormatting(text) else { return (text, nil) }
        switch PasteFormat.choose(bundleID: bundleID, site: site, code: CodeApps.isCode(bundleID)) {
        case .raw: return (text, nil)
        case .plain: return (RichText.plain(fromMarkdown: text), nil)
        case .rich: return (RichText.plain(fromMarkdown: text), RichText.html(fromMarkdown: text.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
    }

    /// A file a request found: opened, or shown in the Finder when opening it would run it.
    static func openFound(_ url: URL) {
        let file = (try? URL(resolvingAliasFileAt: url)) ?? url
        let values = try? file.resourceValues(forKeys: [.isDirectoryKey, .isExecutableKey])
        if FoundFile.isProgram(pathExtension: file.pathExtension, isDirectory: values?.isDirectory == true, isExecutable: values?.isExecutable == true) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else { NSWorkspace.shared.open(url) }
    }

    // MARK: The card

    func showAnswer(_ card: AnswerCard) {
        answerTask?.cancel()
        cardKeys.appeared(); answer = card; answerArmed = !card.streaming
        flashOutcome?()
    }
    /// Return in the card: the answer goes where the request was made, or, with no field, on the clipboard.
    func useAnswer() {
        guard let card = answer, !card.streaming else { return }
        switch card.onReturn {
        case .openFile: if let first = card.files.first { AppModel.openFound(first) }; closeAnswer(); return
        case .close: closeAnswer(); return
        case .copy, .insert: break
        }
        guard card.onReturn == .insert, let target = answerTarget else { copyAnswer(); return }
        // Busy: the card stays, and Return works again once the writing is over.
        guard !busy else { return }
        let paste = pasteForm(card.text, bundleID: target.bundleID, site: SiteReader.site(of: target), settings: settings)
        closeAnswer()
        forgetFailure()
        setPhase(.inserting)
        activeTask = Task { [weak self] in
            guard let self else { return }
            defer { self.setPhase(.idle) }
            do { self.status = try await self.inserter.insert(paste.text, html: paste.html, target: target); self.outcome = Outcome.of(delivery: self.status); self.notePaste(paste.text, delivery: self.status, target: target) }
            catch { if !Task.isCancelled { self.notify(error.localizedDescription); self.status = "Couldn't paste"; self.outcome = .failed } }
        }
    }
    func copyAnswer() {
        guard let card = answer else { return }
        copy(card.files.isEmpty ? RichText.plain(fromMarkdown: card.text) : card.files.map(\.path).joined(separator: "\n"))
        closeAnswer()
    }
    func closeAnswer() { answer = nil; answerTarget = nil; answerArmed = false; boxClosed(); flashOutcome?() }
    /// The box is gone: what it said stays in memory for ten minutes, then goes.
    func boxClosed() {
        guard !conversation.isEmpty else { return }
        conversation = []
        let closed = Date(); memory.closedAt = closed
        memoryTask?.cancel()
        memoryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Assistant.Memory.lasts + 1) * 1_000_000_000)
            guard let self, !Task.isCancelled, self.answer == nil, self.memory.closedAt == closed else { return }
            self.memory = Assistant.Memory()
        }
    }

    // MARK: Calls

    /// Every few seconds while meeting detection is on: the apps on a call are checked, and a call
    /// that starts or ends is said in a notification, with buttons to record or to stop.
    func watchMeetings() {
        meetingWatchTimer?.invalidate(); meetingWatchTimer = nil
        guard runsServices, settings.meetingDetection else { meetingOffer = nil; return }
        meetingWatchTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in Task { @MainActor in self?.checkCalls() } }
    }
    private func checkCalls() {
        let known = Set(MeetingWatch.apps.keys).union(Places.browsers)
        var calls = Set<String>()
        for user in MicrophoneUsers.now() {
            guard let app = MeetingWatch.owner(of: user.bundleID, known: known) else { continue }
            if let name = MeetingWatch.apps[app] { calls.insert(name); continue }
            // A browser: only a tab on a site for calls, as the browser's own window shows it.
            guard let browser = NSRunningApplication.runningApplications(withBundleIdentifier: app).first,
                  let host = SiteReader.pageURL(inWindowOf: browser.processIdentifier)?.host, let name = MeetingWatch.site(host: host) else { continue }
            calls.insert(name)
        }
        let recording: Bool = { if case .recording = meeting { return true }; return false }()
        switch meetingWatch.update(calls: calls, now: Date().timeIntervalSinceReferenceDate, recording: recording) {
        case .offer(let app)?:
            guard meeting == .idle else { return }
            meetingOffer = app
            SystemNotice.post(lang("Record it and write the notes?", "Registrarla e scrivere le note?"), title: lang("Call on \(app)", "Chiamata su \(app)"), id: Self.callNotice, category: "verb.call.offer",
                              buttons: [.init(id: "call.record", title: lang("Record", "Registra"))])
        case .ended(let app)?:
            meetingEnded = app
            SystemNotice.post(lang("Stop and write the notes.", "Ferma e scrivi le note."), title: lang("Call on \(app) ended?", "Chiamata su \(app) finita?"), id: Self.callNotice, category: "verb.call.ended",
                              buttons: [.init(id: "call.stop", title: lang("Stop", "Ferma")), .init(id: "call.keep", title: lang("Keep going", "Continua"))])
        case nil: if meetingOffer != nil, !calls.contains(meetingOffer ?? "") { meetingOffer = nil; SystemNotice.withdraw(Self.callNotice) }
        }
    }
    func acceptMeetingOffer() {
        guard let app = meetingOffer else { return }
        meetingOffer = nil
        meetingWatch.recording(app)
        startMeeting()
    }
    func endCall() { meetingEnded = nil; stopMeeting() }
    func keepCall() { meetingEnded = nil }
    /// A button on a notification was pressed.
    func noticeAction(_ action: String) {
        switch action {
        case "call.record": acceptMeetingOffer()
        case "call.stop": endCall()
        case "call.keep": keepCall()
        default: break
        }
    }
    /// One notification at a time for a call: its end replaces the offer to record it.
    static let callNotice = "verb.call"

    // MARK: Hints of the first days, shown on Home

    /// Modifiers held alone and let go: the dictation keys may have been meant.
    func lonePress(_ modifiers: KeyModifiers, held: Double) {
        guard !busy, tip == nil, let dictation = settings.keyOptions.dictation, dictation.isModifierOnly else { return }
        var coaching = settings.coachingState
        guard coaching.lonePress(modifiers, held: held, dictation: dictation.modifiers, recent: &lonePresses, now: Date()) else { return }
        settings.coachingState = coaching
        tip = HomeTip.shown(.otherKeys, over: tip)
    }
    /// A microphone took this long to open: slow ones are said, once a week.
    func microphoneOpened(id: String, name: String, seconds: Double) {
        var coaching = settings.coachingState
        guard coaching.microphoneOpened(id, seconds: seconds, history: &microphoneOpenings, now: Date()) else { return }
        settings.coachingState = coaching
        let shown = String(format: "%.1f", seconds)
        notify("\(name.isEmpty ? "The microphone" : name) takes \(shown) s to start, so your first words can be lost. Wait for the start sound, or test the microphones in Settings → Audio.")
    }
    /// Typing a long text by hand in the first days: a reminder that speaking is quicker.
    func typedLong(_ count: Int) {
        guard !busy, answer == nil, tip == nil, settings.keyOptions.dictation != nil else { return }
        var coaching = settings.coachingState
        guard coaching.nudge(typed: count, lastDictation: history.first(where: { $0.mode == .dictation })?.createdAt, now: Date()) else { return }
        settings.coachingState = coaching
        tip = HomeTip.shown(.sayIt, over: tip)
    }
}
