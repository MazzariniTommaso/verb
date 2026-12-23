import AppKit
import ApplicationServices
import VerbCore

/// A paste Verb made, to find again: what went in, when, and the field it went to.
struct PastedText {
    let text: String
    let at: Date
    let target: TextTarget
    let replaced: LastPaste.Replaced
}

// The last paste, found again in its field: the edit keys take it as the selection when nothing is
// selected, and the undo keys take it out. Both ask `LastPaste` first, and nothing is touched unless
// the field in front still holds exactly that text right before the cursor.

extension AppModel {
    /// Remembers a paste that went in. Text that was only kept, or went nowhere, is not remembered.
    func notePaste(_ text: String, delivery: String, target: TextTarget?) {
        guard delivery.hasPrefix("Paste sent"), let target, target.element != nil, !target.secure else { return }
        lastPaste = PastedText(text: text, at: Date(), target: target, replaced: inserter.replaced)
    }

    /// Whether the last paste is still right before the cursor of the field `now`, within `window`.
    func lastPasteVerdict(of now: TextTarget?, window: TimeInterval) -> LastPaste.Verdict {
        guard let paste = lastPaste else { return .expired }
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
    /// cursor, is selected so the edit goes on as with any selection. Nil leaves everything as it was,
    /// and the keys ask for a selection. Not done when the edit couldn't start anyway, so the text is
    /// never left selected for nothing.
    func selectingLastPaste(_ seen: TextTarget?) -> TextTarget? {
        guard let seen, let paste = lastPaste, ownEditor == nil, seen.pid != ProcessInfo.processInfo.processIdentifier, !seen.secure,
              settings.cleanupProvider != .off, writerReady, let element = seen.element, let cursor = seen.range,
              KeyRole.action(for: .command, selection: selectionKind(of: seen), lastPaste: lastPasteVerdict(of: seen, window: LastPaste.editWindow)) == .editLastDictation else { return nil }
        let length = LastPaste.length(of: paste.text)
        guard setRange(CFRange(location: cursor.location - length, length: length), of: element) else { return nil }
        // An app that took the range but shows another text there: the cursor goes back where it was.
        if let again = TextTarget.capture(includeSelection: true, details: false), again.selection == paste.text { return again }
        _ = setRange(cursor, of: element)
        return nil
    }

    /// The undo keys: the text Verb just pasted comes out again, and what it replaced goes back, if it
    /// is still right before the cursor. The dictation stays in History.
    func undoPaste() {
        guard !busy else { return }
        let now = TextTarget.capture(details: false)
        guard let paste = lastPaste, let element = now?.element, let cursor = now?.range,
              lastPasteVerdict(of: now, window: LastPaste.undoWindow) == .ready else { hint("Nothing to undo: the text changed after the paste."); return }
        guard let back = LastPaste.restored(after: paste.replaced) else { hint("The paste replaced text Verb can’t bring back. Press ⌘Z in the app."); return }
        let length = LastPaste.length(of: paste.text), start = cursor.location - length, restored = LastPaste.length(of: back)
        // Whether the field now holds what was there before. An app may say yes without doing it, or
        // leave what it wrote selected.
        func undone() -> Bool {
            guard restored == 0 else { return FieldContext.text(element, CFRange(location: start, length: restored)) == back }
            guard let after = TextTarget.selectedRange(element), after.location == start, after.length == 0 else { return false }
            return FieldContext.text(element, CFRange(location: start, length: length)) != paste.text
        }
        // Selected by its range, then replaced.
        guard setRange(CFRange(location: start, length: length), of: element),
              AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, back as CFString) == .success,
              undone() else {
            _ = setRange(cursor, of: element)
            hint("Couldn’t take the text out. Press ⌘Z in the app."); return
        }
        _ = setRange(CFRange(location: start + restored, length: 0), of: element)
        lastPaste = nil
        status = "Paste undone"; outcome = .none
        Announcer.say(lang("Paste undone", "Incolla annullata"))
    }

    private func setRange(_ range: CFRange, of element: AXUIElement) -> Bool {
        var range = range
        guard let value = AXValueCreate(.cfRange, &range) else { return false }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) == .success
    }
}
