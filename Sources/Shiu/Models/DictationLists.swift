import Foundation

/// A snapshot for one hold. Never send the inactive list to the reader.
struct DictationHints: Codable, Equatable {
    let favorites: [String]
    let vocabulary: [String]
    let strict: Bool

    init(_ prefs: UserDefaults) {
        let saved = prefs.stringArray(forKey: DictationList.favorites.key) ?? []
        favorites = prefs.bool(forKey: Self.onlyKey) ? saved : []
        vocabulary = favorites.isEmpty ? prefs.stringArray(forKey: DictationList.vocabulary.key) ?? [] : []
        strict = prefs.bool(forKey: Self.strictKey)
    }

    static let onlyKey = "pt.onlyFavorites"
    static let strictKey = "pt.rejectUncertain"

    // Punctuation may change capitalization. Restore whole terms, longest first,
    // without joining words across punctuation or altering surrounding text.
    func restore(_ text: String) -> String {
        guard !vocabulary.isEmpty else { return text }
        func partOfWord(_ c: Character?) -> Bool {
            guard let c else { return false }
            return c.isLetter || c.isNumber || c == "_"
        }
        let terms = vocabulary.sorted { $0.count > $1.count }
        var rest = text[...], output = ""
        while let first = rest.first {
            if first.isLetter, !partOfWord(output.last),
               let term = terms.first(where: { term in
                   let prefix = rest.prefix(term.count)
                   return prefix.lowercased() == term.lowercased() &&
                          !partOfWord(rest.dropFirst(prefix.count).first)
               }) {
                output += term
                rest = rest.dropFirst(term.count)
            } else {
                output.append(first)
                rest = rest.dropFirst()
            }
        }
        return output
    }
}

enum DictationList {
    case favorites, vocabulary
    var key: String { self == .favorites ? "pt.favoritePhrases" : "pt.vocabulary" }
    var title: String { self == .favorites ? "Frases favoritas" : "Vocabulário pessoal" }

    struct InvalidLine: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    func parse(_ text: String) throws -> [String] {
        var lines = [String](), seen = Set<String>()
        let letters = "abcdefghijklmnopqrstuvwxyzáàâãçéêíóôõúù"
        let allowed = letters + " " + (self == .favorites ? ".,!?…'’-:;()" : "")
        for (index, raw) in text.components(separatedBy: .newlines).enumerated() {
            let line = raw.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if line.isEmpty { continue }
            let start = "Linha \(index + 1) · "
            guard lines.count < 50 else { throw InvalidLine(message: "Use até 50 linhas por lista.") }
            guard line.count <= 120 else { throw InvalidLine(message: start + "Use até 120 caracteres.") }
            let lower = line.lowercased()
            guard lower.allSatisfy({ allowed.contains($0) && $0.utf8.count <= 3 }) else {
                throw InvalidLine(message: start + "Use letras em português e escreva números por extenso.")
            }
            let key = lower.split { !$0.isLetter }.joined(separator: " ")
            guard !key.isEmpty else { throw InvalidLine(message: start + "Escreva pelo menos uma palavra.") }
            guard seen.insert(key).inserted else { throw InvalidLine(message: start + "Esta entrada já está na lista.") }
            lines.append(line)
        }
        return lines
    }

    func save(_ lines: [String], in prefs: UserDefaults) {
        if lines.isEmpty { prefs.removeObject(forKey: key) }
        else { prefs.set(lines, forKey: key) }
        if self == .favorites && lines.isEmpty { prefs.removeObject(forKey: DictationHints.onlyKey) }
    }
}
