import AppKit
import ApplicationServices
import VerbCore

/// A paste Verb made, to find again: what went in, when, and the field it went to.
struct PastedText {
    let text: String
    let at: Date
    let target: TextTarget
}

// The last paste, found again in its field: the edit keys edit it when nothing is selected. They ask
// `LastPaste` first, and nothing is touched unless the field in front still holds exactly that text
// right before the cursor.

extension AppModel {
    /// Remembers a paste that went in. Text that was only kept, or went nowhere, is not remembered.
    func notePaste(_ text: String, delivery: String, target: TextTarget?) {
        guard delivery.hasPrefix("Paste sent"), let target, target.element != nil, !target.secure else { return }
        lastPaste = PastedText(text: text, at: Date(), target: target)
    }

    /// Whether a paste, the last one unless another is named, is still right before the cursor of
    /// the field `now`, within `window`.
    func lastPasteVerdict(of now: TextTarget?, paste: PastedText? = nil, window: TimeInterval) -> LastPaste.Verdict {
        guard let paste = paste ?? lastPaste else { return .expired }
        func sameField() -> Bool {
            guard let now, now.pid == paste.target.pid, let then = paste.target.element, let element = now.element else { return false }
            let terminal = CodeBundles.terminals.contains(paste.target.bundleID)
            return FieldIdentity.same(element: CFEqual(then, element), title: paste.target.title, titleNow: terminal ? nil : TextTarget.windowTitle(element, pid: now.pid), before: nil, beforeNow: nil, terminal: terminal)
        }
        func before() -> String? {
            guard let element = now?.element, let cursor = now?.range, cursor.length == 0 else { return nil }
            let length = LastPaste.length(of: paste.text)
            guard cursor.location >= length else { return nil }
            AXUIElementSetMessagingTimeout(element, 0.5)
            return FieldContext.text(element, CFRange(location: cursor.location - length, length: length))
        }
        return LastPaste.verdict(pasted: paste.text, age: Date().timeIntervalSince(paste.at), window: window, sameField: sameField(), before: before())
    }

    /// The edit keys with nothing selected: the dictation just made, if it is still right before the
    /// cursor. Nothing is selected yet: that waits until the new text goes in (`replace`), so an edit
    /// that doesn't happen leaves the field as it was.
    func pasteToEdit(_ seen: TextTarget?) -> PastedText? {
        guard let seen, let paste = lastPaste, ownEditor == nil, seen.pid != ProcessInfo.processInfo.processIdentifier, !seen.secure, seen.element != nil, seen.range != nil,
              KeyRole.action(for: .command, selection: selectionKind(of: seen), lastPaste: lastPasteVerdict(of: seen, window: LastPaste.editWindow)) == .editLastDictation else { return nil }
        return paste
    }

    /// An edit of the last dictation goes in: it is selected now that the new text is ready and the
    /// keys are up, if it is still right before the cursor, and the new text takes its place. When
    /// nothing is sent to the app, the cursor goes back where it was.
    func replace(_ paste: PastedText, with text: String, html: String?, recording: () -> Bool, late: @escaping () -> Void) async throws -> String {
        // As `insert` does, and before anything is selected: what you typed meanwhile would replace it.
        _ = await inserter.lateCopy?.value
        guard try await inserter.keysReleased(recording: recording) else { return TextInserter.keysHeld }
        let now = TextTarget.capture(details: false)
        // Its age was checked when the keys went down.
        guard let element = now?.element, let cursor = now?.range,
              LastPaste.maySelect(lastPasteVerdict(of: now, paste: paste, window: .infinity), keysHeld: TextInserter.modifierKeysDown) else { return TextInserter.keptMoved }
        let length = LastPaste.length(of: paste.text)
        guard setRange(CFRange(location: cursor.location - length, length: length), of: element) else { return TextInserter.keptMoved }
        var sent = false
        defer { if LastPaste.putsCursorBack(selected: true, pasteSent: sent) { _ = setRange(cursor, of: element) } }
        // An app that took the range may show another text there.
        guard let selected = TextTarget.capture(includeSelection: true), selected.selection == paste.text else { return TextInserter.keptMoved }
        do {
            let delivery = try await inserter.insert(text, html: html, target: selected, requireSelection: true, recording: recording, late: late)
            sent = inserter.sentPaste
            return delivery
        } catch {
            sent = inserter.sentPaste
            throw error
        }
    }

    private func setRange(_ range: CFRange, of element: AXUIElement) -> Bool {
        var range = range
        guard let value = AXValueCreate(.cfRange, &range) else { return false }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) == .success
    }
}
