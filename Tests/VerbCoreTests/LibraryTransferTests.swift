import XCTest
@testable import VerbCore

/// Snippets that fill themselves in, and moving the library in and out as CSV or JSON.
final class LibraryTransferTests: XCTestCase {
    func testSnippetVariablesFillInTheirLanguage() {
        var parts = DateComponents(); parts.year = 2026; parts.month = 9; parts.day = 26; parts.hour = 14; parts.minute = 5
        let date = Calendar(identifier: .gregorian).date(from: parts)!
        let filled = SnippetVariables.fill("Oggi {data}, alle {ora}, {giorno}. Today {date} at {time}, {weekday}. Copied: {appunti}", now: date, clipboard: { "ciao" })
        XCTAssertEqual(filled, "Oggi 26 settembre 2026, alle 14:05, sabato. Today 26 September 2026 at 14:05, Saturday. Copied: ciao")
        XCTAssertEqual(SnippetVariables.fill("Nessuna variabile {qui}", now: date), "Nessuna variabile {qui}", "unknown names stay as written")
        // A password on the clipboard goes into the text that is pasted, never into the one that is kept.
        let withheld = SnippetVariables.fill("Accesso: {appunti} e {clipboard}.", now: date, clipboard: { String(SnippetVariables.secretMark) })
        XCTAssertEqual(SnippetVariables.reveal(withheld, secret: "s3greto&\""), "Accesso: s3greto&\" e s3greto&\".")
        XCTAssertEqual(SnippetVariables.withhold(withheld), "Accesso:  e .")
        XCTAssertEqual(SnippetVariables.reveal("Ciao", secret: nil), "Ciao")
        XCTAssertEqual(SnippetVariables.reveal("<p>" + String(SnippetVariables.secretMark) + "</p>", secret: RichText.escaped("a<b")), "<p>a&lt;b</p>")
    }

    func testAPastedPasswordIsNotTheLastDictation() {
        let mark = String(SnippetVariables.secretMark)
        XCTAssertTrue(SnippetVariables.holdsSecret("Accesso: \(mark)."))
        XCTAssertFalse(SnippetVariables.holdsSecret("Accesso: s3greto."), "only a clipboard marked as a password leaves the mark")
        XCTAssertEqual(SnippetVariables.lastDictation("Ciao Marco.", before: "prima"), "Ciao Marco.")
        XCTAssertEqual(SnippetVariables.lastDictation("Accesso: \(mark).", before: "prima"), "Accesso: .")
        // Nothing but the password: the dictation before stays the last one.
        XCTAssertEqual(SnippetVariables.lastDictation(" \(mark) ", before: "prima"), "prima")
    }

    func testTheCursorStopsWhereTheSnippetSays() {
        let filled = SnippetVariables.fill("Gentile {cursore},\ngrazie. {cursor}")
        XCTAssertEqual(filled, "Gentile \u{E000},\ngrazie. ", "only the first cursor counts")
        let placed = SnippetVariables.placeCursor(in: filled)
        XCTAssertEqual(placed.text, "Gentile ,\ngrazie. ")
        XCTAssertEqual(placed.back, 10)
        XCTAssertEqual(SnippetVariables.placeCursor(in: "no mark").back, 0)
    }

    func testCSVRoundTripWithCommasQuotesAndLineBreaks() throws {
        let snippets = [Snippet(trigger: "la mia firma", expansion: "Tommaso, \"Verb\"\nMilano"), Snippet(trigger: "indirizzo", expansion: "Via Roma 1; Milano")]
        let csv = LibraryTransfer.csv(snippets: snippets)
        let back = try LibraryTransfer.snippets(from: Data(csv.utf8), isCSV: true)
        XCTAssertEqual(back.map(\.trigger), ["la mia firma", "indirizzo"])
        XCTAssertEqual(back.map(\.expansion), snippets.map(\.expansion))
    }

    func testAnItalianExportOpensInColumnsAndComesBack() throws {
        let snippets = [Snippet(trigger: "la mia firma", expansion: "Tommaso; Milano"), Snippet(trigger: "città", expansion: "Perché sì")]
        let csv = LibraryTransfer.csv(snippets: snippets, italian: true)
        XCTAssertTrue(csv.hasPrefix("\u{FEFF}frase;testo\n"), "a byte-order mark, semicolons and Italian headers")
        let back = try LibraryTransfer.snippets(from: Data(csv.utf8), isCSV: true)
        XCTAssertEqual(back.map(\.trigger), ["la mia firma", "città"])
        XCTAssertEqual(back.map(\.expansion), snippets.map(\.expansion))
        let words = try LibraryTransfer.vocabulary(from: Data(LibraryTransfer.csv(vocabulary: [VocabularyEntry(word: "Tommaso", heardAs: "Tomaso")], italian: true).utf8), isCSV: true)
        XCTAssertEqual(words.map(\.word), ["Tommaso"]); XCTAssertEqual(words.map(\.heardAs), ["Tomaso"])
    }

    func testItalianExcelSemicolonsAndHeaders() throws {
        let csv = "parola;sentito come\r\nTommaso;Tomaso\r\nVerb;\r\n"
        let words = try LibraryTransfer.vocabulary(from: Data(csv.utf8), isCSV: true)
        XCTAssertEqual(words.map(\.word), ["Tommaso", "Verb"])
        XCTAssertEqual(words.map(\.heardAs), ["Tomaso", ""])
    }

    func testImportOnlyAddsWhatIsNew() throws {
        var existing = [VocabularyEntry(word: "Verb"), VocabularyEntry(word: "Claude", heardAs: "cloud")]
        let incoming = [VocabularyEntry(word: "verb"), VocabularyEntry(word: "Claudio", heardAs: "Cloud"), VocabularyEntry(word: "Atlas"), VocabularyEntry(word: "la mia firma")]
        let outcome = LibraryTransfer.merge(incoming, into: &existing, snippets: [Snippet(trigger: "la mia firma", expansion: "…")])
        XCTAssertEqual(outcome, LibraryTransfer.Outcome(added: 1, skipped: 3), "a repeat, a mishearing already mapped and a snippet phrase are left out")
        XCTAssertEqual(existing.map(\.word), ["Verb", "Claude", "Atlas"])
        var snippets = [Snippet(trigger: "firma", expansion: "A")]
        XCTAssertEqual(LibraryTransfer.merge([Snippet(trigger: "Firma", expansion: "B"), Snippet(trigger: "saluti", expansion: "Cari saluti")], into: &snippets, vocabulary: existing), LibraryTransfer.Outcome(added: 1, skipped: 1))
    }

    func testJSONKeepsFormattedSnippets() throws {
        let data = try LibraryTransfer.json(snippets: [Snippet(trigger: "firma", expansion: "**Tommaso**\nVerb", formatted: true), Snippet(trigger: "saluti", expansion: "Cari saluti")])
        let back = try LibraryTransfer.snippets(from: data, isCSV: false)
        XCTAssertEqual(back.map(\.isFormatted), [true, false])
        var existing: [Snippet] = []
        XCTAssertEqual(LibraryTransfer.merge(back, into: &existing, vocabulary: []), LibraryTransfer.Outcome(added: 2, skipped: 0))
        XCTAssertEqual(existing.map(\.isFormatted), [true, false], "the import keeps it too")
        XCTAssertNil(try LibraryTransfer.snippets(from: Data(#"[{"trigger": "ciao", "expansion": "Ciao!"}]"#.utf8), isCSV: false).first?.formatted, "a file without it imports as before")
    }

    func testVerbJSONAndPlainLists() throws {
        let data = try LibraryTransfer.json(vocabulary: [VocabularyEntry(word: "Atlas", heardAs: "atlas client")])
        XCTAssertEqual(try LibraryTransfer.vocabulary(from: data, isCSV: false).first?.heardAs, "atlas client")
        let plain = Data(#"[{"word": "Mecum"}]"#.utf8)
        XCTAssertEqual(try LibraryTransfer.vocabulary(from: plain, isCSV: false).map(\.word), ["Mecum"])
        XCTAssertThrowsError(try LibraryTransfer.snippets(from: Data("{}".utf8), isCSV: false))
    }

    func testTransformsImportOnlyWhatIsNewAndWithoutKeys() {
        let keys = KeyBinding(modifiers: [.control, .option], keyCode: 18, label: "⌃ ⌥ 1")
        var existing = [Transform(name: "Polish", instruction: "Improve it.", keys: keys)]
        let incoming = [Transform(name: "polish", instruction: "Something else."),
                        Transform(name: "Bullet points", instruction: "Turn it into a list.", keys: keys),
                        Transform(name: " ", instruction: "No name."),
                        Transform(name: "Empty", instruction: "")]
        XCTAssertEqual(LibraryTransfer.merge(incoming, into: &existing), LibraryTransfer.Outcome(added: 1, skipped: 3))
        XCTAssertEqual(existing.map(\.name), ["Polish", "Bullet points"])
        XCTAssertNil(existing[1].keys, "keys could clash with the ones in use: they are chosen again")
        XCTAssertNotEqual(existing[1].id, incoming[1].id)
    }
}
