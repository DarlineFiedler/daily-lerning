@testable import DailyHangul
import XCTest

final class VocabCSVTests: XCTestCase {

    func testParsesSemicolon() {
        let rows = VocabCSV.parse("가다;gehen;Beispiel")
        XCTAssertEqual(rows, [VocabCSV.Row(word: "가다", meaning: "gehen", example: "Beispiel")])
    }

    func testParsesCommaAndTab() {
        XCTAssertEqual(VocabCSV.parse("먹다,essen"), [VocabCSV.Row(word: "먹다", meaning: "essen", example: nil)])
        XCTAssertEqual(VocabCSV.parse("물\t Wasser"), [VocabCSV.Row(word: "물", meaning: "Wasser", example: nil)])
    }

    func testSkipsInvalidAndEmptyLines() {
        let rows = VocabCSV.parse("""
        가다;gehen

        nur-ein-feld
        먹다;essen
        """)
        XCTAssertEqual(rows.map(\.word), ["가다", "먹다"])
    }

    func testTrimsWhitespace() {
        let rows = VocabCSV.parse("  사과 ;  Apfel  ")
        XCTAssertEqual(rows, [VocabCSV.Row(word: "사과", meaning: "Apfel", example: nil)])
    }

    func testExportRoundTripsCoreFields() {
        let apple = Vocab(word: "사과", meaning: "Apfel", example: "Ein Beispiel")
        let csv = VocabCSV.export([apple])
        let lines = csv.split(separator: "\n")
        XCTAssertEqual(lines.first, "word;meaning;example;topik;group;status") // Header
        XCTAssertTrue(csv.contains("사과;Apfel;Ein Beispiel"))
    }

    // MARK: - TOPIK-Niveau (4. Spalte)

    func testParsesTopikLevel() {
        // Wort;Bedeutung;Beispiel(leer);TOPIK – römische Kurzform, groß-/kleinschreibungsegal.
        XCTAssertEqual(VocabCSV.parse("가다;gehen;;I").first?.topik, .one)
        XCTAssertEqual(VocabCSV.parse("가다;gehen;;ii").first?.topik, .two)
        // Beispiel + Niveau nebeneinander bleiben getrennt.
        let row = VocabCSV.parse("가다;gehen;Beispiel;II").first
        XCTAssertEqual(row?.example, "Beispiel")
        XCTAssertEqual(row?.topik, .two)
    }

    func testTopikMissingColumnIsNil() {
        XCTAssertNil(VocabCSV.parse("가다;gehen").first?.topik)
        XCTAssertNil(VocabCSV.parse("가다;gehen;Beispiel").first?.topik)
    }

    func testTopikInvalidValueIsNil() {
        XCTAssertNil(VocabCSV.parse("가다;gehen;;X").first?.topik)
        XCTAssertNil(VocabCSV.parse("가다;gehen;;7").first?.topik)
        XCTAssertNil(VocabCSV.parse("가다;gehen;; ").first?.topik)
    }

    func testTopikNumericLevelsMapToBands() {
        // Offizielle Level 1–2 ⇒ TOPIK I, 3–6 ⇒ TOPIK II.
        XCTAssertEqual(VocabCSV.parse("가다;gehen;;1").first?.topik, .one)
        XCTAssertEqual(VocabCSV.parse("가다;gehen;;2").first?.topik, .one)
        XCTAssertEqual(VocabCSV.parse("가다;gehen;;3").first?.topik, .two)
        XCTAssertEqual(VocabCSV.parse("가다;gehen;;6").first?.topik, .two)
    }

    func testExportIncludesTopikAndRoundTrips() {
        let vocab = Vocab(word: "사과", meaning: "Apfel", topik: .two)
        let csv = VocabCSV.export([vocab])
        XCTAssertTrue(csv.contains("사과;Apfel;;II"))
        XCTAssertEqual(VocabCSV.parse(csv).first?.topik, .two)
    }

    func testExportEscapesSemicolons() {
        let tricky = Vocab(word: "a;b", meaning: "x")
        let csv = VocabCSV.export([tricky])
        XCTAssertTrue(csv.contains("\"a;b\""))
    }

    // MARK: - CSV-/Formula-Injection (Issue #102)

    func testExportNeutralizesFormulaInjection() {
        // Felder, die mit = + - @ (oder Tab/CR) beginnen, dürfen nicht als Formel
        // ausgewertet werden – Export stellt ihnen ein führendes ' voran.
        let attack = Vocab(word: "=1+1", meaning: "@SUM(A1)", example: "-2+3")
        let csv = VocabCSV.export([attack])
        let cells = csv.split(separator: "\n")[1].split(separator: ";", omittingEmptySubsequences: false)
        XCTAssertEqual(String(cells[0]), "'=1+1")
        XCTAssertEqual(String(cells[1]), "'@SUM(A1)")
        XCTAssertEqual(String(cells[2]), "'-2+3")
    }

    func testExportNeutralizesAndStillQuotesDelimiter() {
        // Trigger-Zeichen UND Semikolon: erst ' voranstellen, dann quoten.
        let tricky = Vocab(word: "=a;b", meaning: "x")
        let csv = VocabCSV.export([tricky])
        XCTAssertTrue(csv.contains("\"'=a;b\""))
    }

    func testExportLeavesHarmlessFieldsUnchanged() {
        // Unkritische Werte bekommen kein führendes '.
        let apple = Vocab(word: "사과", meaning: "Apfel", example: "Ein Beispiel")
        let csv = VocabCSV.export([apple])
        XCTAssertTrue(csv.contains("사과;Apfel;Ein Beispiel"))
        XCTAssertFalse(csv.contains("'사과"))
    }

    func testRoundTripStripsFormulaNeutralization() {
        // Export→Re-Import muss verlustfrei sein: das beim Export vorangestellte '
        // wird beim Import wieder entfernt (auch bei gequoteten Feldern), sodass z.B.
        // eine Grammatik-Endung „-습니다" den Zyklus unverändert übersteht.
        let entries = [
            Vocab(word: "-습니다", meaning: "@formell", example: "=a;b"),
            Vocab(word: "사과", meaning: "Apfel", example: "Ein Beispiel")
        ]
        let rows = VocabCSV.parse(VocabCSV.export(entries))
        XCTAssertEqual(rows, [
            VocabCSV.Row(word: "-습니다", meaning: "@formell", example: "=a;b"),
            VocabCSV.Row(word: "사과", meaning: "Apfel", example: "Ein Beispiel")
        ])
    }

    func testImportKeepsGenuineLeadingApostrophe() {
        // Ein echtes Apostroph (kein Trigger danach) darf beim Import erhalten bleiben.
        let rows = VocabCSV.parse("'cause;weil")
        XCTAssertEqual(rows, [VocabCSV.Row(word: "'cause", meaning: "weil", example: nil)])
    }

    func testSkipsExportHeaderRow() {
        // Eine exportierte Kopfzeile darf beim Re-Import nicht als Vokabel landen.
        let rows = VocabCSV.parse("word;meaning;example;group;status\n가다;gehen")
        XCTAssertEqual(rows, [VocabCSV.Row(word: "가다", meaning: "gehen", example: nil)])
    }

    func testParsesQuotedDelimiter() {
        // Trennzeichen innerhalb von Quotes zählt nicht; "" wird zu ".
        let rows = VocabCSV.parse("\"a;b\";\"sagt \"\"hallo\"\"\"")
        XCTAssertEqual(rows, [VocabCSV.Row(word: "a;b", meaning: "sagt \"hallo\"", example: nil)])
    }

    func testExportThenParseRoundTrips() {
        // Export → Parse ergibt die Kernfelder zurück (Header + Zusatzspalten ignoriert).
        let vocabs = [
            Vocab(word: "사과", meaning: "Apfel", example: "Ein Beispiel"),
            Vocab(word: "a;b", meaning: "x;y", example: nil)
        ]
        let parsed = VocabCSV.parse(VocabCSV.export(vocabs))
        XCTAssertEqual(parsed, [
            VocabCSV.Row(word: "사과", meaning: "Apfel", example: "Ein Beispiel"),
            VocabCSV.Row(word: "a;b", meaning: "x;y", example: nil)
        ])
    }

    func testExportFileWritesCSVWithIdenticalContent() throws {
        let vocabs = [
            Vocab(word: "사과", meaning: "Apfel", example: "Ein Beispiel"),
            Vocab(word: "a;b", meaning: "x;y", example: nil)
        ]
        let url = try VocabCSV.exportFile(vocabs)
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertEqual(url.pathExtension, "csv")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        // Datei-Inhalt ist exakt der String-Export (nur on-demand als Datei geschrieben).
        let content = try String(contentsOf: url, encoding: .utf8)
        XCTAssertEqual(content, VocabCSV.export(vocabs))
    }

    func testExportFileRemovesStaleExports() throws {
        // Simulierte Export-Datei eines früheren Tages im selben Temp-Verzeichnis.
        let stale = FileManager.default.temporaryDirectory
            .appendingPathComponent("DailyHangul-Vokabeln-2000-01-01.csv")
        try "alt".write(to: stale, atomically: true, encoding: .utf8)

        let url = try VocabCSV.exportFile([Vocab(word: "사과", meaning: "Apfel", example: nil)])
        defer { try? FileManager.default.removeItem(at: url) }

        // Die alte Datei wurde aufgeräumt, die neue existiert.
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    // MARK: - Mehrsprachige Bedeutungen (Issue #29)

    func testParsesHeaderTaggedMeanings() throws {
        let rows = VocabCSV.parse("""
        word;meaning;meaning:en;example
        개;Hund;dog;귀엽다
        """)
        XCTAssertEqual(rows.count, 1)
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row.word, "개")
        XCTAssertEqual(row.meaning, "Hund")
        XCTAssertEqual(row.example, "귀엽다")
        XCTAssertEqual(row.meaningsByLanguage, ["en": "dog"])
    }

    func testHeaderColumnOrderIsFlexible() throws {
        // Spaltenreihenfolge egal – Zuordnung erfolgt über den Header, nicht die Position.
        let rows = VocabCSV.parse("""
        meaning:en;word;meaning
        dog;개;Hund
        """)
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row.word, "개")
        XCTAssertEqual(row.meaning, "Hund")
        XCTAssertEqual(row.meaningsByLanguage, ["en": "dog"])
    }

    func testHeaderTaggedCodeIsNormalized() {
        let rows = VocabCSV.parse("word;meaning;meaning:EN\n개;Hund;dog")
        XCTAssertEqual(rows.first?.meaningsByLanguage, ["en": "dog"])
    }

    func testExportTaggedMeaningsRoundTrips() {
        let dog = Vocab(word: "개", meaning: "Hund", example: nil)
        dog.meaningsByLanguage = ["en": "dog"]
        let cat = Vocab(word: "고양이", meaning: "Katze", example: nil) // keine EN-Bedeutung
        let csv = VocabCSV.export([dog, cat])

        // Header enthält die getaggte Spalte.
        XCTAssertEqual(csv.split(separator: "\n").first, "word;meaning;meaning:en;example;topik;group;status")

        let parsed = VocabCSV.parse(csv)
        XCTAssertEqual(parsed.first(where: { $0.word == "개" })?.meaningsByLanguage, ["en": "dog"])
        // Wort ohne EN-Bedeutung trägt keine getaggte Sprache.
        XCTAssertEqual(parsed.first(where: { $0.word == "고양이" })?.meaningsByLanguage, [:])
    }

    func testExportWithoutTaggedMeaningsKeepsLegacyFormat() {
        // Ohne getaggte Sprachen bleibt das Format exakt wie bisher (keine meaning:-Spalte).
        let csv = VocabCSV.export([Vocab(word: "사과", meaning: "Apfel", example: nil)])
        XCTAssertEqual(csv.split(separator: "\n").first, "word;meaning;example;topik;group;status")
        XCTAssertFalse(csv.contains("meaning:"))
    }

    func testLegacyPositionalFormatStillImports() {
        // Ohne Kopfzeile greift weiterhin der positionsbasierte Pfad, ohne getaggte Sprachen.
        let rows = VocabCSV.parse("개;Hund;귀엽다")
        XCTAssertEqual(rows, [VocabCSV.Row(word: "개", meaning: "Hund", example: "귀엽다")])
        XCTAssertEqual(rows.first?.meaningsByLanguage, [:])
    }

    func testExportEscapesLanguageCodeContainingDelimiter() throws {
        // Ein (frei eingegebener) Sprachcode mit Trennzeichen darf die Spaltenstruktur
        // nicht zerreißen: die Kopfzeile wird gequotet, der Re-Import bleibt korrekt.
        let v = Vocab(word: "개", meaning: "Hund")
        v.meaningsByLanguage = ["e;n": "dog"]
        let csv = VocabCSV.export([v])
        XCTAssertTrue(csv.contains("\"meaning:e;n\""), "Kopfzeilen-Spalte muss gequotet sein")

        let row = try XCTUnwrap(VocabCSV.parse(csv).first)
        XCTAssertEqual(row.word, "개")
        XCTAssertEqual(row.meaning, "Hund") // keine Spaltenverschiebung
        XCTAssertEqual(row.meaningsByLanguage["e;n"], "dog")
    }

    // MARK: - Mehrzeilige Felder (Issue #205)

    func testExportThenParseKeepsMultilineExample() throws {
        // Export → Import darf einen mehrzeiligen Beispielsatz weder kürzen noch eine
        // Müll-Vokabel aus der zweiten Zeile erzeugen; TOPIK bleibt erhalten.
        let vocabs = [
            Vocab(word: "가다", meaning: "gehen", example: "Satz1\nSatz2", topik: .two),
            Vocab(word: "먹다", meaning: "essen")
        ]
        let parsed = VocabCSV.parse(VocabCSV.export(vocabs))
        XCTAssertEqual(parsed.count, 2)
        let first = try XCTUnwrap(parsed.first)
        XCTAssertEqual(first.example, "Satz1\nSatz2")
        XCTAssertEqual(first.topik, .two)
        XCTAssertEqual(parsed.last?.word, "먹다")
    }

    func testPositionalFormatKeepsQuotedLineBreak() {
        let rows = VocabCSV.parse("가다;gehen;\"Zeile1\nZeile2\"\n먹다;essen")
        XCTAssertEqual(rows, [
            VocabCSV.Row(word: "가다", meaning: "gehen", example: "Zeile1\nZeile2"),
            VocabCSV.Row(word: "먹다", meaning: "essen", example: nil)
        ])
    }

    func testParsesCRLFLineEndingsAndQuotedCRLF() {
        let rows = VocabCSV.parse("가다;gehen;\"Zeile1\r\nZeile2\"\r\n먹다;essen\r\n")
        XCTAssertEqual(rows, [
            VocabCSV.Row(word: "가다", meaning: "gehen", example: "Zeile1\r\nZeile2"),
            VocabCSV.Row(word: "먹다", meaning: "essen", example: nil)
        ])
    }

    func testExportQuotesCarriageReturn() {
        let csv = VocabCSV.export([Vocab(word: "가다", meaning: "gehen", example: "a\rb")])
        XCTAssertTrue(csv.contains("\"a\rb\""), "Feld mit CR muss gequotet sein")
        XCTAssertEqual(VocabCSV.parse(csv).first?.example, "a\rb")
    }

    func testUnbalancedQuoteDoesNotSwallowFollowingLines() {
        // Ein verirrtes, nie geschlossenes Quote darf den Rest des Imports nicht
        // verschlucken – die folgenden Zeilen werden wie bisher zeilenweise gelesen.
        let rows = VocabCSV.parse("물;Wasser\n안녕;\"hallo\n먹다;essen")
        XCTAssertEqual(rows.map(\.word), ["물", "안녕", "먹다"])
        XCTAssertEqual(rows.last?.meaning, "essen")
    }

    func testStrayMidFieldQuotesDoNotMergeLines() {
        // Quotes mitten im Feld öffnen kein gequotetes Feld – zwei verirrte `"` auf
        // verschiedenen Zeilen dürfen die Zeilen dazwischen nicht verschmelzen.
        let rows = VocabCSV.parse("물;Wasser \"kalt\n안녕;hallo\n먹다;essen\"\n가다;gehen")
        XCTAssertEqual(rows.map(\.word), ["물", "안녕", "먹다", "가다"])
    }

    func testQuotedFieldAfterLeadingSpaceKeepsLineBreak() {
        let rows = VocabCSV.parse("가다; gehen; \"Zeile1\nZeile2\"\n먹다;essen")
        XCTAssertEqual(rows.first?.example, "Zeile1\nZeile2")
        XCTAssertEqual(rows.count, 2)
    }
}
