import AppKit
import XCTest
@testable import FaleMenos

/// The Portuguese practice script, its reading rules and how a session follows them.
final class PracticePortugueseTests: XCTestCase {
    private func matches(_ transcript: String, _ id: String, language: String = "pt-BR") -> Bool {
        PracticeMatch.matches(transcript, phrase: PortugueseCorpus.all.first { $0.id == id }!, language: language)
    }

    private var prefs: UserDefaults {
        let suite = "com.github.fonsecajr.falemenos.ptbr.tests." + UUID().uuidString
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return UserDefaults(suiteName: suite)!
    }

    func testPromptsHaveUniqueKeysAndFitTheReadingArea() {
        let all = PortugueseCorpus.all
        XCTAssertEqual(all.count, 66)
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        XCTAssertEqual(Set(all.map(\.text)).count, all.count)
        let font = NSFont.systemFont(ofSize: 30, weight: .semibold)
        for phrase in all {
            XCTAssertTrue((3...10).contains(phrase.text.split(separator: " ").count), phrase.id)
            XCTAssertFalse(phrase.text.contains(where: \.isNumber), phrase.id)
            let size = (phrase.text as NSString).boundingRect(
                with: NSSize(width: 480, height: CGFloat.greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font]
            )
            XCTAssertLessThanOrEqual(size.height, 3 * (font.ascender - font.descender + font.leading), phrase.id)
        }
    }

    func testLabelsMirrorTheEnglishCorpusAndEverySetCoversEveryPool() {
        XCTAssertEqual(PortugueseCorpus.version, "pt-BR-v1")
        XCTAssertEqual(PortugueseCorpus.all.map(\.id), PracticeCorpus.all.map(\.id))
        XCTAssertEqual(PortugueseCorpus.all.map(\.focus), PracticeCorpus.all.map(\.focus))
        var recent: [String] = []
        for _ in 0..<128 {
            let prompts = PortugueseCorpus.session(excluding: Set(recent))
            XCTAssertEqual(prompts.count, 6)
            XCTAssertTrue(prompts.allSatisfy { PortugueseCorpus.all.contains($0) })
            let ids = prompts.map(\.id)
            XCTAssertEqual(Set(ids).count, 6)
            XCTAssertTrue(Set(ids).isDisjoint(with: recent))
            XCTAssertTrue(Set(prompts.map(\.focus)).isSuperset(of: ["closures", "transitions", "numbers", "contrast"]))
            recent = Array(recent.suffix(6)) + ids
        }
    }

    func testEveryPromptMatchesOnlyItselfAcrossTheCorpus() {
        for phrase in PortugueseCorpus.all {
            let heard = "  “" + phrase.text.uppercased().replacingOccurrences(of: " ", with: "\n  ") + "” "
            let hits = PortugueseCorpus.all.filter { PracticeMatch.matches(heard, phrase: $0, language: "pt-BR") }
            XCTAssertEqual(hits, [phrase], phrase.id)
        }
    }

    func testAccentsWrittenDigitsAndContractionsReadAsTheSameWords() {
        for (id, text) in [
            ("a01", "bom dia pessoal"), ("a01", "BOM DIA, PESSOAL!"),
            ("a02", "pode mudar a reuniao para sexta"), ("a02", "Pode mudar a reunião pra sexta?"),
            ("p08", "copie a mensagem em uma página em branco"), ("p08", "copie a mensagem NUM página em branco"),
            ("p15", "eu volto em um instante"),
            ("n01", "podemos começar às 9 e meia"), ("n01", "podemos comecar as nove e meia?"),
            ("n03", "o primeiro trem sai as 6 e 15"), ("n05", "mude a data para o dia 3 de maio"),
            ("n13", "o placar final foi 2 a 1."), ("n15", "coloque 1 timer de 15 minutos"),
            ("c11", "a porta da frente está trancada"), ("c12", "a porta da frente esta destrancada")
        ] {
            XCTAssertTrue(matches(text, id), text)
        }
    }

    func testNegationDirectionAndOrderAreNeverInferred() {
        for (id, text) in [
            ("a01", ""), ("a01", "…  !"), ("a01", "bom dia"), ("a01", "boa noite pessoal"),
            ("a01", "bom bom dia pessoal"), ("a02", "pode mudar a reunião para sábado"),
            ("c01", "não consigo ir na segunda"), ("c02", "consigo ir na segunda"),
            ("c13", "deixe a luz apagada por enquanto"), ("c14", "deixe a luz acesa por enquanto"),
            ("c15", "vou conferir os horários do voo"), ("c16", "vou conferir os horários do trem"),
            ("c07", "mostre os notas da semana passada"),
            ("n09", "o total deu cinquenta reais"), ("n15", "coloque um timer de cinquenta minutos"),
            ("n11", "me encontre na plataforma para"),
            ("n13", "o placar final foi dois para um")
        ] {
            XCTAssertFalse(matches(text, id), text)
        }
        // A written sign or percentage is not read as the same words.
        let minutes = PortugueseCorpus.all.first { $0.id == "n14" }!
        XCTAssertFalse(PracticeMatch.matches("deixe um intervalo de -10 minutos", phrase: minutes, language: "pt-BR"))
        XCTAssertFalse(PracticeMatch.matches("deixe um intervalo de 10% minutos", phrase: minutes, language: "pt-BR"))
    }

    func testRulesFollowTheNamedLanguage() {
        // English reads a digit as its word. Portuguese rules have no such word.
        let platform = PracticeCorpus.all.first { $0.id == "n11" }!
        XCTAssertTrue(PracticeMatch.matches("Meet me on platform 4.", phrase: platform))
        XCTAssertFalse(PracticeMatch.matches("Meet me on platform 4.", phrase: platform, language: "pt-BR"))
        XCTAssertEqual(Reader.bundledLanguage, "en")
    }

    func testScriptFollowsTheReaderLanguage() {
        XCTAssertEqual(PracticeScript.forLanguage("en").version, "en-GB-v1")
        XCTAssertEqual(PracticeScript.forLanguage("").language, "en")
        XCTAssertEqual(PracticeScript.forLanguage("PT-br").language, "pt-BR")
        XCTAssertEqual(PracticeScript.forLanguage("pt").version, "pt-BR-v1")
        XCTAssertEqual(PracticeScript.forLanguage("pt-BR").all.map(\.id), PortugueseCorpus.all.map(\.id))
        XCTAssertNil(PracticeScript.forPhrases([]))
        XCTAssertNil(PracticeScript.forPhrases(Array(PortugueseCorpus.all.prefix(3)) + Array(PracticeCorpus.all.prefix(3))))
        XCTAssertEqual(PracticeScript.forPhrases(Array(PortugueseCorpus.all.prefix(6)))?.version, "pt-BR-v1")
        XCTAssertEqual(PracticeScript.forPhrases(Array(PracticeCorpus.all.prefix(6)))?.version, "en-GB-v1")
        var unknown = Array(PracticeCorpus.all.prefix(6))
        unknown[0] = PracticePhrase(id: "z99", text: "x", focus: "y")
        XCTAssertNil(PracticeScript.forPhrases(unknown))
    }

    @MainActor
    func testSessionSpeaksTheLanguageOfItsReader() {
        let english = PracticeSession(reader: Reader(), prefs: prefs)
        defer { english.dispose() }
        XCTAssertTrue(english.phrases.allSatisfy { PracticeCorpus.all.contains($0) })
        XCTAssertEqual(english.practiceNotice, "O leitor instalado reconhece inglês. A prática fica neste Mac.")
        let experimental = PracticeSession(reader: Reader(), prefs: prefs, language: "pt")
        defer { experimental.dispose() }
        XCTAssertTrue(experimental.phrases.allSatisfy { PortugueseCorpus.all.contains($0) })
        XCTAssertTrue(experimental.practiceNotice.contains("experimental em português"))
        XCTAssertFalse(experimental.recordsClip)
        let portuguese = PracticeSession(reader: Reader(), prefs: prefs, language: "pt-BR")
        defer { portuguese.dispose() }
        XCTAssertTrue(portuguese.phrases.allSatisfy { PortugueseCorpus.all.contains($0) })
        XCTAssertEqual(portuguese.practiceNotice, "O compartilhamento não está disponível. A prática fica neste Mac.")
    }

    @MainActor
    func testOfflinePracticeInPortugueseAdvancesOnlyOnThePrompt() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let recorder = PracticeRecorder()
        let reader = Reader()
        reader.usePunctuation = false
        let practice = PracticeSession(reader: reader, prefs: prefs, language: "pt-BR",
                                       uploader: PracticeUpload(endpoint: nil, directory: root), recorder: recorder)
        defer { practice.dispose() }
        func hold() {
            XCTAssertFalse(practice.busy)
            practice.cue = .starting
            practice.confirmHold()
            recorder.onFirstFrame?()
            XCTAssertEqual(practice.cue, .recording)
        }
        practice.start()
        XCTAssertFalse(practice.recordsClip)
        hold()
        practice.release()
        practice.receive(.init(event: "final", id: 1, text: "palavras erradas"))
        practice.receive(.init(event: "boundary"))
        XCTAssertFalse(practice.busy)
        XCTAssertEqual(practice.index, 0)
        XCTAssertTrue(practice.message.contains("palavras erradas"))

        // A reader spells accents either way and may write a number as digits.
        let spoken = practice.phrases.enumerated().map { $0.element.text.folding(
            options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR")) }
        for (i, prompt) in practice.phrases.enumerated() {
            XCTAssertEqual(practice.phrase, prompt)
            hold()
            practice.receive(.init(event: "pending", id: i, text: spoken[i]))
            XCTAssertTrue(practice.processing)
            XCTAssertTrue(practice.needsRelease)
            practice.receive(.init(event: "boundary"))
            XCTAssertEqual(practice.index, i)
            practice.receive(.init(event: "final", id: i, text: spoken[i]))
            practice.release()
            XCTAssertTrue(practice.matched)
            XCTAssertFalse(practice.busy)
            XCTAssertTrue(practice.accepted.isEmpty)
        }
        XCTAssertEqual(practice.page, .complete)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }
}
