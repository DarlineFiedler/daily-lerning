import Foundation

/// „Fast richtig"-Synonyme für Schreib-Karten (Bedeutung→Wort) in
/// `PracticeSession.buildItems`: Nachschlage normalisierte Bedeutungs-Variante → Kandidaten (mit Pool-Position), einmal
/// je Session aufgebaut (#207). Zwei Wörter sind bedeutungsgleich, wenn sich ihre
/// Variantenmengen schneiden – exakt die Semantik von `AnswerChecker.isCorrect`.
struct SynonymIndex {
    private let byVariant: [String: [(position: Int, vocab: Vocab)]]

    init(candidates: [Vocab], meaningLanguage: String?) {
        var byVariant: [String: [(position: Int, vocab: Vocab)]] = [:]
        for (position, candidate) in candidates.enumerated() {
            let variants = AnswerChecker.variants(of: candidate.meaning(forLanguage: meaningLanguage))
            for variant in variants {
                byVariant[variant, default: []].append((position, candidate))
            }
        }
        self.byVariant = byVariant
    }

    /// Wörter aller *anderen* Kandidaten mit gleicher Bedeutung, in Pool-Reihenfolge.
    func synonyms(of vocab: Vocab, meaningLanguage: String?) -> [String] {
        var matches: [Int: Vocab] = [:]
        for variant in AnswerChecker.variants(of: vocab.meaning(forLanguage: meaningLanguage)) {
            for hit in byVariant[variant] ?? [] where hit.vocab.id != vocab.id {
                matches[hit.position] = hit.vocab
            }
        }
        return matches.sorted { $0.key < $1.key }.map(\.value.word)
    }
}
