import Foundation

/// Tells whether the field Verb is about to paste into is still the one the dictation was for.
public enum FieldIdentity {
    /// A window title without what apps change on their own while you speak: unread counts,
    /// the edited dot, spinners. Nil when nothing is left to compare.
    public static func plainTitle(_ title: String?) -> String? {
        guard let title else { return nil }
        let letters = String(String.UnicodeScalarView(title.lowercased().unicodeScalars.filter { CharacterSet.letters.contains($0) }))
        return letters.isEmpty ? nil : letters
    }

    /// Whether the field in front now is the one dictated into. Some apps keep one field for
    /// every conversation or file, so the same field must also be in the same window, with the
    /// same text before the cursor. A field the app drew again, as a chat may when a message
    /// arrives, counts as the same when its window and the text before the cursor match and
    /// there is text to compare. Terminals retitle themselves as they work: there the field is enough.
    public static func same(element: Bool, title: String?, titleNow: String?, before: String?, beforeNow: String?, terminal: Bool) -> Bool {
        if terminal { return element }
        let then = plainTitle(title), now = plainTitle(titleNow)
        if element {
            let sameWindow = then == nil || now == nil || then == now
            let sameText = before == nil || beforeNow == nil || before == beforeNow
            return sameWindow && sameText
        }
        guard let then, let now, then == now, let before, let beforeNow, !before.isEmpty else { return false }
        return before == beforeNow
    }
}

extension FieldIdentity {
    /// What the paste does with a target read from an app that didn't answer in time.
    public enum AtPaste: Equatable, Sendable {
        /// The field was read: it is compared with the one in front.
        case compare
        /// The paste key was just pressed: the field in front now is the one meant.
        case readAgain
        /// There is nothing to compare with, so the text stays as the last dictation.
        case keep
    }
    public static func atPaste(unanswered: Bool, justAsked: Bool) -> AtPaste { !unanswered ? .compare : justAsked ? .readAgain : .keep }
    /// Whether a later reading, made while you still speak, takes the place of one the app didn't answer.
    public static func anchors(samePid: Bool, unanswered: Bool) -> Bool { samePid && !unanswered }
}

extension FieldIdentity {
    /// Whether a dictation that waited for another to be pasted takes the field as it is now.
    /// Its target was read as the keys went down, and the paste before it moved the cursor: if the
    /// same field of the same app, in the same window, is still in front, the cursor is where
    /// this one belongs. Anywhere else the old target stays, and the usual check of the move applies.
    public static func refreshesQueuedTarget(pastedSince: Bool, samePid: Bool, sameElement: Bool, title: String?, titleNow: String?) -> Bool {
        guard pastedSince, samePid, sameElement else { return false }
        let then = plainTitle(title), now = plainTitle(titleNow)
        return then == nil || now == nil || then == now
    }
}

/// What an app said about the text it copied.
/// The selection of an app that hides it from Accessibility, as copying it told.
public enum CopiedSelection: Equatable, Sendable {
    case text(String)
    /// Something came that may not be a selection: a line the editor also copies with only a
    /// cursor, or something that isn't text.
    case unsure
    /// Nothing was copied, or the app says nothing was selected.
    case nothing
    /// The app couldn't be asked: the keys were still held, or the field was gone.
    case unasked
    /// What an edit or a request is about: only what was surely selected.
    public var selected: String { if case .text(let text) = self { text } else { "" } }
    /// Whether text can go where the cursor is without taking the place of anything.
    public var isSurelyEmpty: Bool { self == .nothing }
    /// An app that says characters are selected, and gave no text for them, never has nothing selected.
    public func given(selectionLength: Int?) -> CopiedSelection { self == .nothing && (selectionLength ?? 0) > 0 ? .unsure : self }
}

public enum CopiedText {
    /// VS Code, Cursor and their kin copy the whole line when nothing is selected, and say so in
    /// the JSON they put on the clipboard next to the text.
    public static func isWholeLine(metadata: String) -> Bool {
        guard let data = metadata.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return object["isFromEmptySelection"] as? Bool == true
    }

    /// Editors, VS Code and its kin among them, copy the whole line when nothing is selected.
    public static func copiesLine(_ bundleID: String) -> Bool { CodeBundles.editors.contains(bundleID) || bundleID.hasPrefix("com.jetbrains.") }

    /// Editors such as Sublime Text and JetBrains' don't say that they did: there, one line with its
    /// newline may be only the cursor's.
    public static func isUnmarkedLine(_ text: String, bundleID: String) -> Bool {
        guard copiesLine(bundleID), text.last?.isNewline == true else { return false }
        return !text.dropLast().contains(where: \.isNewline)
    }

    /// What a ⌘C told of the selection. `changed`: the app put something on the clipboard;
    /// `text` and `metadata`: what it put there.
    public static func selection(changed: Bool, text: String?, metadata: String?, bundleID: String) -> CopiedSelection {
        // An editor that copies the line with only a cursor always copies something: silence there is an
        // app slow to answer, not an empty selection.
        guard changed else { return copiesLine(bundleID) ? .unsure : .nothing }
        // What the app says goes: its whole line, copied from an empty selection, is nothing selected.
        if let metadata, isWholeLine(metadata: metadata) { return .nothing }
        guard let text else { return .unsure }
        if text.allSatisfy(\.isWhitespace) { return .nothing }
        if metadata == nil, isUnmarkedLine(text, bundleID: bundleID) { return .unsure }
        return .text(text)
    }

    /// The extra kinds of data a Chromium or Electron app put on the clipboard, by name. They
    /// travel together as one pickled record: its size, a count, then each name and value as
    /// UTF-16, every part padded to four bytes.
    public static func chromiumCustomData(_ data: Data) -> [String: String] {
        let bytes = [UInt8](data)
        var offset = 4
        func number() -> Int? {
            guard offset + 4 <= bytes.count else { return nil }
            let value = Int(bytes[offset]) | Int(bytes[offset + 1]) << 8 | Int(bytes[offset + 2]) << 16 | Int(bytes[offset + 3]) << 24
            offset += 4
            return value
        }
        func text() -> String? {
            guard let count = number(), count >= 0, count < 10_000_000 else { return nil }
            let length = count * 2
            guard offset + length <= bytes.count else { return nil }
            let units = stride(from: offset, to: offset + length, by: 2).map { UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8 }
            offset += (length + 3) & ~3
            return String(decoding: units, as: UTF16.self)
        }
        guard let entries = number(), entries >= 0, entries < 10_000 else { return [:] }
        var result: [String: String] = [:]
        for _ in 0..<entries {
            guard let name = text(), let value = text() else { break }
            result[name] = value
        }
        return result
    }
}

/// What quitting does with the clipboard: what you had is given back, or the clipboard is cleared
/// where giving it back would leave a password there for good.
public enum ClipboardAtQuit: Equatable, Sendable {
    case leave, giveBack, clear
    /// `holdsVerbs`: what is there is Verb's, a paste or a copy it asked for. `passwordPutBack`:
    /// it is a password Verb put back and was going to clear.
    public static func step(holdsVerbs: Bool, savedIsPassword: Bool, passwordPutBack: Bool) -> ClipboardAtQuit {
        if passwordPutBack { return .clear }
        guard holdsVerbs else { return .leave }
        return savedIsPassword ? .clear : .giveBack
    }
}

/// The watch for an app slower to copy than Verb waits: it gives the clipboard its contents back
/// over that late copy, and never over one of yours. It also says whether there may have been a
/// selection, so that a text isn't then written over it.
public enum LateCopy {
    public enum Step: Equatable, Sendable { case wait, putBack, stop }
    /// Only a clipboard nothing has touched is watched: a later change is then the app's late copy.
    public static func isWatched(changed: Bool) -> Bool { !changed }
    /// What you had goes back over a late copy, except a password, which isn't written back later.
    public static func putsBack(holdsPassword: Bool) -> Bool { !holdsPassword }
    /// Whether the watch, ending at this look, leaves it possible that something was selected: the app's
    /// copy came, or you did something and it may still come unseen. One that only ran out found nothing.
    public static func leavesDoubt(_ step: Step) -> Bool { step != .wait }
    /// Whether a key of yours may have put something on the clipboard: one pressed with ⌘ that
    /// reaches an app. Typing, Return and Escape copy nothing, and a key Verb takes reaches no app.
    /// A click always may.
    public static func mayCopy(command: Bool, takenByVerb: Bool) -> Bool { command && !takenByVerb }
    /// At each look, from the moment Verb asks for the copy. Once you click or press a ⌘ key, what
    /// the clipboard holds may be your own copy: it is neither read as the selection nor written over.
    public static func step(changed: Bool, inputSeen: Bool) -> Step { inputSeen ? .stop : changed ? .putBack : .wait }
}
