@testable import DailyHangul
import XCTest

/// Prüft die reine Lückentext-Logik (ohne UI): brauchbare Beispielsätze erkennen
/// und das gesuchte Wort im Satz durch eine Lücke ersetzen.
final class ClozeTextTests: XCTestCase {
    func testUsableExampleReturnsTrimmedNonEmpty() {
        let vocab = Vocab(word: "가다", meaning: "gehen", example: "  학교에 가다  ")
        XCTAssertEqual(ClozeText.usableExample(for: vocab), "학교에 가다")
    }

    func testUsableExampleNilForMissing() {
        XCTAssertNil(ClozeText.usableExample(for: Vocab(word: "가", meaning: "g")))
    }

    func testUsableExampleNilForBlank() {
        XCTAssertNil(ClozeText.usableExample(for: Vocab(word: "가", meaning: "g", example: "   ")))
    }

    func testBlankedReplacesWordWithGap() {
        XCTAssertEqual(ClozeText.blanked(example: "학교에 가다", word: "가다"),
                       "학교에 \(ClozeText.blank)")
    }

    func testBlankedIsCaseInsensitive() {
        XCTAssertEqual(ClozeText.blanked(example: "I Go home", word: "go"),
                       "I \(ClozeText.blank) home")
    }

    func testBlankedKeepsSentenceWhenWordAbsent() {
        // Gebeugte Form: das Grundwort steht nicht wörtlich im Satz → ganzer Satz bleibt.
        XCTAssertEqual(ClozeText.blanked(example: "학교에 갔어요", word: "가다"), "학교에 갔어요")
    }

    func testBlankedReplacesEveryOccurrence() {
        // Kommt das Wort mehrfach vor, darf kein Treffer die Antwort verraten.
        XCTAssertEqual(ClozeText.blanked(example: "가다 가다", word: "가다"),
                       "\(ClozeText.blank) \(ClozeText.blank)")
    }

    func testCanClozeRequiresWordInExample() {
        // Wort kommt wörtlich vor → abfragbar.
        XCTAssertTrue(ClozeText.canCloze(Vocab(word: "가다", meaning: "gehen", example: "학교에 가다")))
        // Nur gebeugte Form im Satz → die Lücke würde die Antwort zeigen → nicht abfragbar.
        XCTAssertFalse(ClozeText.canCloze(Vocab(word: "가다", meaning: "gehen", example: "학교에 갔어요")))
        // Kein Beispielsatz → nicht abfragbar.
        XCTAssertFalse(ClozeText.canCloze(Vocab(word: "가다", meaning: "gehen")))
    }

    // MARK: - Wortgrenzen & Partikel (Issue #133)

    func testWordInsideLongerWordIsNotClozed() {
        // `가` steckt in `가방` – das ist ein anderes Wort, keine Lücke.
        let vocab = Vocab(word: "가", meaning: "g", example: "가방에 넣어요")
        XCTAssertFalse(ClozeText.canCloze(vocab))
        XCTAssertEqual(ClozeText.blanked(example: "가방에 넣어요", word: "가"), "가방에 넣어요")
    }

    func testWordInMiddleOfTokenIsNotClozed() {
        XCTAssertFalse(ClozeText.canCloze(Vocab(word: "교", meaning: "x", example: "학교에 가요")))
    }

    func testParticleIsBlankedTogetherWithWord() {
        // Die angehängte Partikel verschwindet mit – sie würde sonst grammatische Info leaken.
        let vocab = Vocab(word: "학교", meaning: "Schule", example: "학교에 가요.")
        XCTAssertTrue(ClozeText.canCloze(vocab))
        XCTAssertEqual(ClozeText.blanked(example: "학교에 가요.", word: "학교"),
                       "\(ClozeText.blank) 가요.")
    }

    func testParticleCombinationIsRecognized() {
        XCTAssertEqual(ClozeText.blanked(example: "학교에서는 공부해요", word: "학교"),
                       "\(ClozeText.blank) 공부해요")
    }

    func testPunctuationAroundTokenIsKept() {
        XCTAssertEqual(ClozeText.blanked(example: "저는 \"학교\".", word: "학교"),
                       "저는 \"\(ClozeText.blank)\".")
    }

    func testNonParticleRemainderIsNotClozed() {
        // `차이가`: Rest `이가` ist keine Partikel → `차` kommt nicht als eigenes Wort vor.
        XCTAssertFalse(ClozeText.canCloze(Vocab(word: "차", meaning: "Auto", example: "차이가 있어요")))
    }

    func testParticleMustFitFinalConsonant() {
        // `차` endet auf Vokal → Subjektpartikel wäre `가`, nicht `이`; `차이` ist ein eigenes Wort.
        XCTAssertFalse(ClozeText.matches(core: "차이", word: "차"))
        XCTAssertTrue(ClozeText.matches(core: "차가", word: "차"))
        // `책` endet auf Konsonant → `을`, nicht `를`.
        XCTAssertTrue(ClozeText.matches(core: "책을", word: "책"))
        XCTAssertFalse(ClozeText.matches(core: "책를", word: "책"))
    }

    func testRieulFinalTakesVowelFormOfRo() {
        XCTAssertTrue(ClozeText.matches(core: "서울로", word: "서울"))
        XCTAssertFalse(ClozeText.matches(core: "서울으로", word: "서울"))
        XCTAssertTrue(ClozeText.matches(core: "집으로", word: "집"))
    }

    func testNonHangulWordAcceptsEitherParticleForm() {
        XCTAssertTrue(ClozeText.matches(core: "Coffee를", word: "coffee"))
        XCTAssertTrue(ClozeText.matches(core: "Coffee을", word: "coffee"))
    }

    func testPunctuationOnlyTokensAreSkipped() {
        XCTAssertEqual(ClozeText.blanked(example: "학교 - 학교!", word: "학교"),
                       "\(ClozeText.blank) - \(ClozeText.blank)!")
    }

    func testBlankedWithEmptyWordKeepsSentence() {
        XCTAssertEqual(ClozeText.blanked(example: "학교에 가요", word: "  "), "학교에 가요")
        XCTAssertFalse(ClozeText.canCloze(Vocab(word: " ", meaning: "x", example: "학교에 가요")))
    }

    // MARK: - Review-Nachträge (#133)

    func testMultiWordEntryIsClozed() {
        let vocab = Vocab(word: "두 번째", meaning: "zweite", example: "두 번째 집이에요")
        XCTAssertTrue(ClozeText.canCloze(vocab))
        XCTAssertEqual(ClozeText.blanked(example: "두 번째 집이에요", word: "두 번째"),
                       "\(ClozeText.blank) 집이에요")
        // Letzter Teil darf Partikel tragen, vordere müssen exakt passen.
        XCTAssertEqual(ClozeText.blanked(example: "여러 가지를 샀어요", word: "여러 가지"),
                       "\(ClozeText.blank) 샀어요")
        XCTAssertFalse(ClozeText.canCloze(Vocab(word: "더 이상", meaning: "x", example: "더 크게 이상해요")))
    }

    func testNonParticleEndingsDoNotMatchOtherWords() {
        XCTAssertFalse(ClozeText.canCloze(Vocab(word: "바", meaning: "Bar", example: "바다에 가요")))
        XCTAssertFalse(ClozeText.canCloze(Vocab(word: "차", meaning: "Auto", example: "차고에 세워요")))
        XCTAssertFalse(ClozeText.canCloze(Vocab(word: "가", meaning: "x", example: "학교에 가요")))
        XCTAssertFalse(ClozeText.canCloze(Vocab(word: "사", meaning: "vier", example: "사랑해요")))
    }

    func testParticleChainsAndPlural() {
        XCTAssertTrue(ClozeText.matches(core: "친구들이", word: "친구"))
        XCTAssertTrue(ClozeText.matches(core: "친구와는", word: "친구"))
        XCTAssertTrue(ClozeText.matches(core: "친구들로", word: "친구"))
        XCTAssertTrue(ClozeText.matches(core: "학교에만", word: "학교"))
        XCTAssertTrue(ClozeText.matches(core: "학교만큼", word: "학교"))
        XCTAssertTrue(ClozeText.matches(core: "선생님께서는", word: "선생님"))
        XCTAssertTrue(ClozeText.matches(core: "학생이지만", word: "학생"))
        XCTAssertTrue(ClozeText.matches(core: "의사예요", word: "의사"))
        XCTAssertFalse(ClozeText.matches(core: "의사이에요", word: "의사"))
        // `들` nur direkt am Wort, nicht hinter einer Partikel.
        XCTAssertFalse(ClozeText.matches(core: "친구에들", word: "친구"))
    }

    func testWordWithPunctuationMatches() {
        XCTAssertTrue(ClozeText.canCloze(Vocab(word: "괜찮아?", meaning: "ok?", example: "정말 괜찮아?")))
        XCTAssertEqual(ClozeText.blanked(example: "정말 괜찮아?", word: "괜찮아?"), "정말 \(ClozeText.blank)?")
    }

    func testInnerPunctuationSeparatesTokens() {
        XCTAssertEqual(ClozeText.blanked(example: "학교(school)에 가요", word: "학교"),
                       "\(ClozeText.blank)(school)에 가요")
        XCTAssertEqual(ClozeText.blanked(example: "학교/회사", word: "회사"), "학교/\(ClozeText.blank)")
    }

    func testDecomposedHangulIsNormalized() {
        let nfdWord = "차".decomposedStringWithCanonicalMapping
        let nfdSentence = "차이가 있어요".decomposedStringWithCanonicalMapping
        XCTAssertFalse(ClozeText.canCloze(Vocab(word: nfdWord, meaning: "Auto", example: nfdSentence)))
        XCTAssertTrue(ClozeText.canCloze(Vocab(word: nfdWord, meaning: "Auto",
                                               example: "차가 빨라요".decomposedStringWithCanonicalMapping)))
    }

    // MARK: - Antwortprüfung (#202)

    func testWholeBlankedTokenIsCorrect() {
        let example = "학교에서는 공부해요"
        XCTAssertTrue(ClozeText.isCorrect(typed: "학교에서는", word: "학교", example: example))
        XCTAssertTrue(ClozeText.isCorrect(typed: "학교", word: "학교", example: example))
        XCTAssertTrue(ClozeText.isCorrect(typed: "  학교에서는  ", word: "학교", example: example))
    }

    func testSpacingAndEdgePunctuationAreIgnored() {
        let example = "학교에서 공부해요."
        XCTAssertTrue(ClozeText.isCorrect(typed: "학교 에서", word: "학교", example: example))
        XCTAssertTrue(ClozeText.isCorrect(typed: "학교에서.", word: "학교", example: example))
    }

    func testOnlyTheSentenceEndingCounts() {
        // Andere Partikel als im Satz: nicht akzeptiert – die Endung steht im Satz fest.
        XCTAssertFalse(ClozeText.isCorrect(typed: "학교가", word: "학교", example: "학교에서는 공부해요"))
        // Ein anderes Wort, das mit dem gesuchten beginnt und auf eine Partikel-Silbe
        // endet, darf nicht als richtig gelten (Review-Befund: 수도 ≠ 수).
        XCTAssertFalse(ClozeText.isCorrect(typed: "수도", word: "수", example: "수가 많아요"))
        XCTAssertFalse(ClozeText.isCorrect(typed: "도로", word: "도", example: "도에 살아요"))
    }

    func testWrongOrEmptyInputIsWrong() {
        let example = "학교에서는 공부해요"
        XCTAssertFalse(ClozeText.isCorrect(typed: "학원에서는", word: "학교", example: example))
        XCTAssertFalse(ClozeText.isCorrect(typed: "", word: "학교", example: example))
        XCTAssertFalse(ClozeText.isCorrect(typed: " . ", word: "학교", example: example))
        // Mehrere Vermutungen auf einmal bringen über den Token-Pfad keinen Punkt.
        XCTAssertFalse(ClozeText.isCorrect(typed: "학원에서는, 학교에서는", word: "학교", example: example))
    }

    func testEveryOccurrenceAndMultiWordEntries() {
        let example = "친구들이 와요. 친구를 만나요"
        XCTAssertTrue(ClozeText.isCorrect(typed: "친구들이", word: "친구", example: example))
        XCTAssertTrue(ClozeText.isCorrect(typed: "친구를", word: "친구", example: example))
        XCTAssertTrue(ClozeText.isCorrect(typed: "여러 가지를", word: "여러 가지", example: "여러 가지를 샀어요"))
        XCTAssertTrue(ClozeText.isCorrect(typed: "여러가지를", word: "여러 가지", example: "여러 가지를 샀어요"))
    }
}
