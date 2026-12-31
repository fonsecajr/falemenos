import Foundation

/// Compare the reader's own transcript with the displayed words. Both sides
/// get the same small set of spelling rules. Order and repetitions matter.
enum PracticeMatch {
    static func matches(_ transcript: String, phrase: PracticePhrase, language: String = "en") -> Bool {
        let heard = words(transcript, language: language)
        return !heard.isEmpty && heard == words(phrase.text, language: language)
    }

    // These forms occur in the practice script. In particular, keep the
    // negative token and distinguish cardinal numbers from ordinals.
    private static let forms: [String: [String]] = [
        "cant": ["can", "not"], "cannot": ["can", "not"],
        "shouldnt": ["should", "not"], "isnt": ["is", "not"],
        "thats": ["that", "is"], "whos": ["who", "is"],
        "ill": ["i", "will"], "youll": ["you", "will"],
        "weve": ["we", "have"], "lets": ["let", "us"],
        "backup": ["back", "up"], "pickup": ["pick", "up"],
        "halfway": ["half", "way"], "weekend": ["week", "end"],
        "everyone": ["every", "one"], "coffeeshop": ["coffee", "shop"],
        "1st": ["first"], "3rd": ["third"], "0": ["nil"],
        "2": ["two"], "3": ["three"], "4": ["four"], "6": ["six"],
        "7": ["seven"], "8": ["eight"], "9": ["nine"], "10": ["ten"],
        "12": ["twelve"], "13": ["thirteen"], "15": ["fifteen"],
        "20": ["twenty"], "30": ["thirty"], "50": ["fifty"]
    ]

    // The Brazilian script spells its numbers. Read them like the digits a
    // reader may write instead, and join the contractions of the same words.
    private static let brazilian: [String: [String]] = [
        "um": ["1"], "uma": ["1"], "dois": ["2"], "duas": ["2"], "tres": ["3"],
        "quatro": ["4"], "cinco": ["5"], "seis": ["6"], "sete": ["7"],
        "oito": ["8"], "nove": ["9"], "dez": ["10"], "onze": ["11"],
        "doze": ["12"], "treze": ["13"], "catorze": ["14"], "quatorze": ["14"],
        "quinze": ["15"], "vinte": ["20"], "trinta": ["30"], "cinquenta": ["50"],
        "num": ["em", "um"], "numa": ["em", "uma"], "pra": ["para"]
    ]

    private static func words(_ input: String, language: String) -> [String] {
        // Do not silently strip a numeric sign or percentage. A score such
        // as 2-0 still has two spoken tokens.
        guard input.range(of: #"(?<!\d)[+−-]\s*\d|\d\s*%"#, options: .regularExpression) == nil else { return [] }
        let brazilian = language.lowercased().hasPrefix("pt")
        // Accents are inaudible on the lips. "não", "nao" and "NÃO" are one word here.
        let text = (brazilian
                    ? input.folding(options: [.diacriticInsensitive, .caseInsensitive],
                                    locale: Locale(identifier: "pt_BR"))
                    : input.lowercased())
            .replacingOccurrences(of: #"(?<=[a-z])\s*['’‘ʼ`]\s*(?=(s|t|ll|ve)\b)"#,
                                  with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\b(ca|should|is)\s+nt\b"#, with: "$1nt", options: .regularExpression)
            .replacingOccurrences(of: #"£\s*(\d+)\b"#, with: "$1 pounds", options: .regularExpression)
        return text.split { $0.isWhitespace || $0.isPunctuation }.flatMap { token -> [String] in
            let table = brazilian ? Self.brazilian : forms
            let words = table[String(token)] ?? [String(token)]
            // "numa" is "em uma", whose article reads like a written "1".
            return brazilian ? words.flatMap { table[$0] ?? [$0] } : words
        }
    }
}
