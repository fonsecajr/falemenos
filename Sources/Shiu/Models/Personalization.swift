import Foundation

/// Movement is the change in mouth opening/width over 190 ms, divided by eye distance.
/// Only the final threshold is persisted. Each take contributes equally, regardless of length.
struct LipCalibration {
    static let key = "pt.motionThreshold.v1"
    static let standard = 0.032
    private var samples: [Double] = []
    private var peaks: [Double] = []

    static func threshold(in prefs: UserDefaults) -> Double {
        let saved = prefs.double(forKey: key)
        return (0.018...0.042).contains(saved) ? saved : standard
    }

    mutating func observe(_ value: Double) {
        if value.isFinite && (0...0.6).contains(value) && samples.count < 600 { samples.append(value) }
    }

    mutating func discardTake() { samples.removeAll() }

    mutating func accept() -> Bool {
        defer { discardTake() }
        guard samples.count >= 12, samples.filter({ $0 > 0.014 }).count >= 5 else { return false }
        let sorted = samples.sorted()
        peaks.append(sorted[(sorted.count - 1) * 4 / 5])
        return true
    }

    var threshold: Double? {
        guard peaks.count == 6 else { return nil }
        let ordered = peaks.sorted()
        return min(0.042, max(0.018, (ordered[2] + ordered[3]) * 0.16))
    }
}

struct ReadingTest {
    struct Attempt {
        let prompt: String
        let raw: String
        let corrected: String
        let bestAlternativeErrors: Int?
        let alternativeCount: Int?

        var correctionDetail: String {
            if raw != corrected { return corrected }
            if raw.isEmpty { return "Sem texto para corrigir." }
            let reference = ReadingTest.tokens(prompt)
            let errors = ReadingTest.distance(reference, ReadingTest.tokens(raw))
            if errors == 0 { return "A leitura já estava correta." }
            guard let alternativeCount else { return "Sem alteração. Comparação indisponível." }
            if alternativeCount == 0 { return "O leitor não gerou outra opção próxima." }
            guard let bestAlternativeErrors, bestAlternativeErrors < errors else {
                return "Nenhuma alternativa teve menos erros."
            }
            if bestAlternativeErrors == 0 { return "O corretor descartou uma opção exata." }
            let difference = errors - bestAlternativeErrors
            let reduction = difference == 1 ? "1 erro a menos" : "\(difference) erros a menos"
            return "Outra opção tinha \(reduction). O corretor manteve a leitura."
        }
    }

    struct Score: Codable, Equatable {
        var words = 0
        var edits = 0
        var exact = 0
        var wer: String {
            guard words > 0 else { return "—" }
            return "\(Int((100 * Double(edits) / Double(words)).rounded()))%"
        }
    }

    private(set) var attempts: [Attempt] = []

    mutating func record(prompt: String, raw: String, corrected: String, alternatives: [String]? = nil) {
        // Only inspect the reference after the decoder and reranker have finished.
        // Neither the selected text nor the score depends on the alternatives.
        let reference = Self.tokens(prompt)
        let best = alternatives?.map { Self.distance(reference, Self.tokens($0)) }.min()
        attempts.append(Attempt(prompt: prompt, raw: raw, corrected: corrected,
                                bestAlternativeErrors: best, alternativeCount: alternatives?.count))
    }

    static func tokens(_ text: String) -> [Substring] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }
    }

    // Levenshtein distance over words counts insertions, deletions and substitutions.
    // More insertions than reference words can legitimately push WER above 100%.
    static func distance(_ reference: [Substring], _ hypothesis: [Substring]) -> Int {
        var row = Array(0...hypothesis.count)
        for (i, source) in reference.enumerated() {
            var next = [i + 1]
            for (j, target) in hypothesis.enumerated() {
                next.append(min(next[j] + 1, row[j+1] + 1, row[j] + (source == target ? 0 : 1)))
            }
            row = next
        }
        return row[hypothesis.count]
    }

    func score(corrected: Bool) -> Score {
        var score = Score()
        for attempt in attempts {
            let reference = Self.tokens(attempt.prompt)
            let errors = Self.distance(reference, Self.tokens(corrected ? attempt.corrected : attempt.raw))
            score.words += reference.count
            score.edits += errors
            if errors == 0 { score.exact += 1 }
        }
        return score
    }

    struct Summary: Codable {
        let raw: Score
        let corrected: Score
        var personalized: Bool?
    }

    var summary: Summary { Summary(raw: score(corrected: false), corrected: score(corrected: true)) }
}
