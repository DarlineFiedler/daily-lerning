@testable import DailyHangul
import XCTest

/// Prüft das Einlesen von Import-Dateien mit Größen- und Zeilen-Obergrenze (Issue #209).
final class VocabImportFileTests: XCTestCase {

    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("VocabImportFileTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private func write(_ data: Data, name: String = "import.csv") throws -> URL {
        let url = tempDir.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func csv(lines count: Int) -> Data {
        Data((0 ..< count).map { "단어\($0);Bedeutung \($0)" }.joined(separator: "\n").utf8)
    }

    private func assertLoadFails(_ url: URL, with expected: VocabImportFile.LoadError,
                                 file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try VocabImportFile.load(from: url), file: file, line: line) { error in
            XCTAssertEqual(error as? VocabImportFile.LoadError, expected, file: file, line: line)
        }
    }

    func testLoadsValidCSV() throws {
        let url = try write(Data("가다;gehen;Beispiel\n먹다;essen".utf8))
        let rows = try VocabImportFile.load(from: url)
        XCTAssertEqual(rows, [
            VocabCSV.Row(word: "가다", meaning: "gehen", example: "Beispiel"),
            VocabCSV.Row(word: "먹다", meaning: "essen", example: nil)
        ])
    }

    func testStripsUTF8ByteOrderMark() throws {
        let url = try write(Data([0xEF, 0xBB, 0xBF]) + Data("word;meaning\n가다;gehen".utf8))
        let rows = try VocabImportFile.load(from: url)
        XCTAssertEqual(rows, [VocabCSV.Row(word: "가다", meaning: "gehen", example: nil)])
    }

    func testRejectsFileLargerThanLimit() throws {
        let url = try write(Data(repeating: UInt8(ascii: "a"), count: VocabImportFile.maxFileBytes + 1))
        assertLoadFails(url, with: .tooLarge)
    }

    func testRejectsInvalidUTF8() throws {
        let url = try write(Data([0xFF, 0xFE, 0xFD, 0x3B, 0x41]))
        assertLoadFails(url, with: .unreadable)
    }

    func testRejectsMissingFile() {
        assertLoadFails(tempDir.appendingPathComponent("gibt-es-nicht.csv"), with: .unreadable)
    }

    func testAcceptsExactlyMaxRows() throws {
        let url = try write(csv(lines: VocabImportFile.maxRows))
        XCTAssertEqual(try VocabImportFile.load(from: url).count, VocabImportFile.maxRows)
    }

    func testRejectsMoreThanMaxRows() throws {
        let url = try write(csv(lines: VocabImportFile.maxRows + 1))
        assertLoadFails(url, with: .tooManyRows)
    }

    func testExceedsRowLimitBoundaries() {
        XCTAssertFalse(VocabImportFile.exceedsRowLimit(0))
        XCTAssertFalse(VocabImportFile.exceedsRowLimit(VocabImportFile.maxRows))
        XCTAssertTrue(VocabImportFile.exceedsRowLimit(VocabImportFile.maxRows + 1))
    }
}
