import XCTest
@testable import VerbCore

/// What Verb keeps on disk: files it can't fully read, the audio kept for Retry, the transforms
/// it starts with and what it remembers of your corrections.
final class DataTests: XCTestCase {
    func testRemoteProcessingTurnedOffAppliesToWorkAlreadyCaptured() {
        var captured = Settings(); captured.allowRemoteProcessing = true; captured.speechProvider = .endpoint
        var live = captured
        XCTAssertTrue(captured.limitingRemote(to: live).allowRemoteProcessing)
        live.allowRemoteProcessing = false
        let sending = captured.limitingRemote(to: live)
        XCTAssertFalse(sending.allowRemoteProcessing)
        XCTAssertEqual(sending.speechProvider, .endpoint, "everything else stays as it was captured")
        // Turned on later, it gives no permission to work captured without it.
        XCTAssertFalse(live.limitingRemote(to: captured).allowRemoteProcessing)
    }

    func testHistoryOffersRetryOnlyWhereItDoesNoHarm() {
        func offered(_ mode: CaptureMode, _ status: SessionStatus, raw: String = "", delivery: String = "") -> Bool {
            DictationRecord(rawText: raw, mode: mode, status: status, delivery: delivery).offersRetry
        }
        XCTAssertTrue(offered(.dictation, .failed))
        XCTAssertTrue(offered(.dictation, .completed, raw: "ciao"))
        XCTAssertFalse(offered(.command, .failed))
        XCTAssertTrue(offered(.ask, .failed, raw: "what is the capital of France?"))
        XCTAssertTrue(offered(.ask, .cancelled), "not yet written down: nothing says what it asks")
        XCTAssertFalse(offered(.ask, .completed, raw: "what is the capital of France?", delivery: "Answered"))
        XCTAssertFalse(offered(.ask, .failed, raw: "registra la riunione", delivery: MacAction.meetingNotStarted))
        XCTAssertFalse(offered(.ask, .failed, raw: "ferma la riunione", delivery: MacAction.meetingNotStopped))
        XCTAssertFalse(offered(.ask, .failed, raw: "ricorda che firmo come Tom"))
        // A request about a selection isn't offered again: the selection isn't kept, only that there was one.
        var about = DictationRecord(rawText: "what does this mean?", mode: .ask, status: .failed)
        about.noteSelection("")
        XCTAssertNil(about.aboutSelection)
        XCTAssertTrue(about.offersRetry)
        about.noteSelection("una frase privata")
        XCTAssertFalse(about.offersRetry)
        let stored = String(decoding: (try? JSONEncoder().encode(about)) ?? Data(), as: UTF8.self)
        XCTAssertFalse(stored.contains("privata"))
        XCTAssertEqual((try? JSONDecoder().decode(DictationRecord.self, from: Data(stored.utf8)))?.offersRetry, false)
        var dictation = DictationRecord(status: .failed)
        dictation.noteSelection("il testo che sostituisco")
        XCTAssertTrue(dictation.offersRetry, "a dictation over a selection can always be written again")
    }

    func testACheckpointIsNeverTakenForTheTranscript() throws {
        var record = DictationRecord(duration: 120)
        record.checkpoint = "the first minute of what was said"
        XCTAssertNil(record.restorableTranscript, "Restore hears the whole recording again")
        XCTAssertEqual(record.heardText, "the first minute of what was said")
        XCTAssertEqual(record.rawText, "")
        record.rawText = "the whole of what was said"
        XCTAssertEqual(record.restorableTranscript, "the whole of what was said")
        XCTAssertEqual(record.heardText, "the whole of what was said")
        // An entry saved without one still opens.
        let data = try JSONEncoder().encode(DictationRecord(rawText: "ciao"))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("checkpoint"))
        XCTAssertNil(try JSONDecoder().decode(DictationRecord.self, from: data).checkpoint)
    }

    func testAnInterruptedRecordingKeepsItsCheckpointWords() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try HistoryStore(paths: try DataPaths(root: root))
        var record = DictationRecord()
        record.checkpoint = "words kept while it recorded"
        try store.save(record)
        XCTAssertEqual(try store.recoverInterrupted(), 1)
        XCTAssertEqual(try store.all().first?.heardText, "words kept while it recorded")
    }

    func testTheLastWordsSkipWhatAMacActionLeft() {
        let action = DictationRecord(rawText: "apri Slack", text: "Slack", mode: .ask, status: .completed, delivery: MacAction.opened + "Slack")
        let answer = DictationRecord(rawText: "capital of France?", text: "Paris.", mode: .ask, status: .completed, delivery: "Answered")
        let dictation = DictationRecord(rawText: "ciao a tutti", text: "Ciao a tutti.", status: .completed, delivery: "Paste sent to Mail")
        XCTAssertEqual([action, dictation].lastText, "Ciao a tutti.")
        XCTAssertEqual([action, dictation].lastOriginal, "ciao a tutti")
        XCTAssertEqual([action, answer, dictation].lastText, "Paris.", "An answer is words")
        for delivery in [MacAction.addedWord, MacAction.remembered, MacAction.searched, MacAction.files, MacAction.noFiles, MacAction.note, MacAction.meetingStarted, MacAction.meetingStopped, MacAction.meetingNotStarted] {
            XCTAssertTrue(DictationRecord(text: "x", mode: .ask, delivery: delivery).isMacAction, delivery)
        }
        XCTAssertFalse(dictation.isMacAction)
        XCTAssertEqual([DictationRecord]().lastText, "")
    }

    private var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("verb-data-tests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    func testSettingsWrittenWithAnOverlayPositionStillLoad() throws {
        for stored in ["notch", "top", "bottom", "classic", "wave"] {
            var saved = Settings(); saved.language = .it; saved.retention = .week
            var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as! [String: Any]
            json["overlay"] = stored; json["notchDrop"] = false
            let loaded = try JSONDecoder().decode(Settings.self, from: JSONSerialization.data(withJSONObject: json))
            XCTAssertEqual(loaded.language, .it, stored)
            XCTAssertEqual(loaded.retention, .week, stored)
        }
    }

    func testSettingsWithAValueThisBuildDoesntKnowKeepEverythingElse() throws {
        var saved = Settings(); saved.language = .it; saved.retention = .week
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as! [String: Any]
        json["cleanupProvider"] = "somewhere-new"
        json.removeValue(forKey: "keepAudio")
        let url = folder.appendingPathComponent("settings.json")
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        let loaded = try JSONStore.load(Settings.self, from: url, fallback: Settings())
        XCTAssertEqual(loaded.language, .it); XCTAssertEqual(loaded.retention, .week)
        XCTAssertEqual(loaded.cleanupProvider, Settings().cleanupProvider)
        XCTAssertEqual(loaded.keepAudio, Settings().keepAudio)
        // The file as it was stays beside it.
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.appendingPathExtension("unreadable").path))
    }

    func testALibraryEntryThatCantBeReadIsLeftOutAndTheRestKept() throws {
        var library = Library(); library.vocabulary = [VocabularyEntry(word: "Verb"), VocabularyEntry(word: "MLX")]
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(library)) as! [String: Any]
        var words = json["vocabulary"] as! [[String: Any]]
        words[0]["id"] = "not a uuid"
        json["vocabulary"] = words
        let url = folder.appendingPathComponent("library.json")
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        let loaded = try JSONStore.load(Library.self, from: url, fallback: Library())
        XCTAssertEqual(loaded.vocabulary.map(\.word), ["MLX"])
        XCTAssertEqual(loaded.transforms.count, library.transforms.count)
    }

    func testAFileThatIsntJSONStillFailsAndIsLeftAlone() throws {
        let url = folder.appendingPathComponent("settings.json")
        try Data("not json".utf8).write(to: url)
        XCTAssertThrowsError(try JSONStore.load(Settings.self, from: url, fallback: Settings()))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "not json")
    }

    func testAFailedDictationKeepsItsRecordingWhenAudioIsntKept() throws {
        let paths = try DataPaths(root: folder)
        let store = try HistoryStore(paths: paths)
        let failed = DictationRecord(status: .failed, audioName: UUID().uuidString + ".wav"), done = DictationRecord(status: .completed, audioName: UUID().uuidString + ".wav")
        for record in [failed, done] { try Data([1, 2, 3]).write(to: paths.audio.appendingPathComponent(record.audioName!)); try store.save(record) }
        // Counted first, as Settings asks before a change that removes anything.
        XCTAssertEqual(try store.pruneCount(retention: .month, keepAudio: false).recordings, 1)
        XCTAssertEqual(try store.pruneCount(retention: .month, keepAudio: true).recordings, 0)
        XCTAssertEqual(try store.pruneCount(retention: .none, keepAudio: true).entries, 2)
        XCTAssertEqual(try store.pruneCount(retention: .day, keepAudio: true, now: Date().addingTimeInterval(2 * 86400)).entries, 2)
        try store.prune(retention: .month, keepAudio: false)
        XCTAssertEqual(try store.pruneCount(retention: .month, keepAudio: false).recordings, 0, "nothing left to remove")
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.audio.appendingPathComponent(failed.audioName!).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.audio.appendingPathComponent(done.audioName!).path))
        // It still expires with the others.
        try store.prune(retention: .month, keepAudio: false, now: Date().addingTimeInterval(15 * 86400))
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.audio.appendingPathComponent(failed.audioName!).path))
    }

    func testRecordingsAndHistoryAreReadableByYouOnly() throws {
        let paths = try DataPaths(root: folder)
        _ = try HistoryStore(paths: paths)
        let recording = paths.audio.appendingPathComponent("take.wav")
        try Data([0]).write(to: recording)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: recording.path)
        _ = try DataPaths(root: folder)
        for url in [recording, folder.appendingPathComponent("history.sqlite")] {
            let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
            XCTAssertEqual(mode, 0o600, url.lastPathComponent)
        }
    }

    func testVerbsOwnTransformsFollowTheLanguageAndEditedOnesStay() {
        XCTAssertEqual(Library(italian: true).transforms.map(\.name), ["Rifinisci", "Rendi conciso", "Traduci in italiano", "Traduci in inglese"])
        var library = Library(italian: false)
        library.transforms.append(Transform(name: "Polish", instruction: "Mine, rewritten."))
        library.transforms[1].instruction = "Shorter, my way."
        let keys = library.transforms.map(\.keys)
        library.localizeStandardTransforms(italian: true)
        XCTAssertEqual(library.transforms.map(\.name), ["Rifinisci", "Make concise", "Traduci in italiano", "Traduci in inglese", "Polish"])
        XCTAssertEqual(library.transforms.map(\.keys), keys)
        library.localizeStandardTransforms(italian: false)
        XCTAssertEqual(library.transforms[0].name, "Polish"); XCTAssertEqual(library.transforms[3].name, "Translate into English")
        // A library written before the names were paired: “Translate to English” and an Italian name with an English prompt.
        var mixed = Library(italian: false)
        mixed.transforms[2].name = "Traduci in italiano"; mixed.transforms[3].name = "Translate to English"
        mixed.localizeStandardTransforms(italian: true)
        XCTAssertEqual(mixed.transforms[2].instruction, Transform.defaults(italian: true)[2].instruction)
        XCTAssertEqual(mixed.transforms[3].name, "Traduci in inglese")
    }

    func testMissingTransformsAreFoundUnderEitherLanguage() {
        var library = Library(italian: true)
        XCTAssertTrue(Transform.missing(from: library.transforms, italian: true).isEmpty)
        XCTAssertTrue(Transform.missing(from: library.transforms, italian: false).isEmpty, "Italian names count in English too")
        library.transforms.remove(at: 1)
        XCTAssertEqual(Transform.missing(from: library.transforms, italian: true).map(\.name), ["Rendi conciso"])
        XCTAssertEqual(Transform.missing(from: library.transforms, italian: false).map(\.name), ["Make concise"])
    }

    func testATurnedDownSuggestionIsRememberedOnlyAsADigest() throws {
        let key = Library.ignoreKey(heard: "Tomaso", word: "Tommaso")
        XCTAssertFalse(key.contains("Tommaso")); XCTAssertEqual(key, Library.ignoreKey(heard: "tomaso", word: "Tommaso"))
        let json = #"{"ignored": ["tomaso→Tommaso"]}"#
        let library = try JSONDecoder().decode(Library.self, from: Data(json.utf8))
        XCTAssertEqual(library.ignored, [key])
    }

    func testSpaceCantHoldADictation() {
        XCTAssertEqual(KeyBinding(modifiers: [.option], keyCode: 49, label: "⌥ Space").problem(hold: true), .spaceIsHandsFree)
        XCTAssertNotEqual(KeyBinding(modifiers: [.option, .command], keyCode: 49, label: "⌥ ⌘ Space").problem(hold: false), .spaceIsHandsFree)
    }

    func testRecordsWithoutTheHandsFreeMarkStillDecode() throws {
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(DictationRecord(handsFree: true))) as! [String: Any]
        json.removeValue(forKey: "handsFree")
        let record = try JSONDecoder().decode(DictationRecord.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(record.handsFree)
    }

    func testWithHistoryOffAFailedTranscriptionKeepsItsRecordingUntilADictationGoesIn() {
        func failed(at said: TimeInterval, mode: CaptureMode = .dictation, raw: String = "", status: SessionStatus = .failed) -> DictationRecord {
            DictationRecord(createdAt: Date(timeIntervalSince1970: said), rawText: raw, mode: mode, status: status, audioName: "\(said).wav")
        }
        var unkept = UnkeptFailures()
        let first = failed(at: 100)
        XCTAssertTrue(unkept.keeps(first, retention: .none))
        XCTAssertFalse(unkept.keeps(first, retention: .month), "with history on the entry is stored as any other")
        XCTAssertFalse(unkept.keeps(failed(at: 1, raw: "ciao"), retention: .none), "the words were heard: they are the last dictation")
        XCTAssertFalse(unkept.keeps(failed(at: 1, mode: .command), retention: .none), "a voice edit can’t be retried")
        XCTAssertFalse(unkept.keeps(failed(at: 1, status: .cancelled), retention: .none), "cancelled on purpose")
        unkept.hold(first, at: Date(timeIntervalSince1970: 110))
        XCTAssertTrue(unkept.keeps(failed(at: 100, status: .cancelled).with(id: first.id), retention: .none), "a retry given up on is still the failure")
        // Said before the failure was known, as one queued behind it: it says nothing about the server.
        XCTAssertEqual(unkept.settle(failed(at: 105, raw: "a", status: .completed)), [])
        // A second failure doesn't take the place of the first.
        let second = failed(at: 120)
        unkept.hold(second, at: Date(timeIntervalSince1970: 130))
        XCTAssertEqual(unkept.records.map(\.id), [second.id, first.id])
        XCTAssertEqual(unkept.joined(with: [failed(at: 110, raw: "stored", status: .completed)]).map(\.createdAt.timeIntervalSince1970), [120, 110, 100])
        // A voice edit that goes through is no dictation.
        XCTAssertEqual(unkept.settle(failed(at: 200, mode: .command, raw: "x", status: .completed)), [])
        XCTAssertEqual(unkept.settle(failed(at: 125, raw: "b", status: .completed)).map(\.id), [first.id], "said after the first failed, before the second did")
        XCTAssertEqual(unkept.records.map(\.id), [second.id])
        // Its own retry going through ends the wait, with nothing else to remove.
        XCTAssertEqual(unkept.settle(failed(at: 120, raw: "c", status: .completed).with(id: second.id)), [])
        XCTAssertTrue(unkept.records.isEmpty)
    }
}

private extension DictationRecord {
    func with(id: UUID) -> DictationRecord { var copy = self; copy.id = id; return copy }
}
