// Local Swift smoke test. No camera, microphone, clipboard, or live user preferences.
import Foundation

@main struct CheckPersonalization {
    @MainActor static func main() {
        let suite = UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        let reader = Reader()
        var received = ""
        reader.receive = { received = $0.text ?? "" }
        let event = ReaderEvent(event: "final", id: 1, text: "ao mesmo tembo", suggestion: "ao mesmo tempo")
        reader.useContext = true
        reader.route(event)
        precondition(received == "ao mesmo tempo")
        reader.useContext = false
        reader.route(event)
        precondition(received == "ao mesmo tembo")

        func take(_ session: PracticeSession, movement: Double, raw: String, suggestion: String? = nil,
                  update: [Float]? = nil) {
            precondition(!session.busy && !session.recordsClip)
            session.cue = .starting
            session.confirmHold()
            for _ in 0..<20 {
                session.receive(.init(event: "face", found: true, movement: movement))
            }
            session.receive(.init(event: "pending", id: 1))
            precondition(session.active)
            session.release()
            session.receive(.init(event: "boundary"))
            precondition(session.processing)
            session.receive(.init(event: "final", id: 1, text: raw, suggestion: suggestion, update: update))
            precondition(!session.busy)
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let file = directory.appendingPathComponent("profile.json")
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = PracticeSession(reader: reader, prefs: prefs, language: "pt", profileURL: file)
        session.start(.calibration)
        take(session, movement: 0, raw: "")
        precondition(session.index == 0)
        for i in 0..<6 {
            precondition(!session.calibrated)
            take(session, movement: i == 1 ? 0.55 : 0.08, raw: "")
        }
        precondition(session.page == .calibrated && session.calibrated)
        precondition(LipCalibration.threshold(in: prefs) == 0.0256)
        session.returnToPlayground()
        precondition(session.page == .playground && session.calibrated)
        session.start(.calibration)
        session.dispose()

        for run in 0..<2 {
            let test = PracticeSession(reader: reader, prefs: prefs, language: "pt", profileURL: file)
            precondition(test.calibrated)
            test.start(.assessment)
            precondition(Set(session.phrases.map(\.id)).isDisjoint(with: test.phrases.map(\.id)))
            for (i, phrase) in test.phrases.enumerated() {
                let text = i == 0 ? "" : i == 1 ? "palavra trocada" : phrase.text
                take(test, movement: 0.07, raw: text, suggestion: i == 1 ? phrase.text : nil)
            }
            precondition(test.page == .report)
            precondition(test.test.summary.raw.exact == 4 && test.test.summary.corrected.exact == 5)
            precondition((test.previousScore != nil) == (run == 1))
            test.dispose()
        }
        let reset = PracticeSession(reader: reader, prefs: prefs, language: "pt", profileURL: file)
        reset.resetCalibration()
        precondition(!reset.calibrated && LipCalibration.threshold(in: prefs) == LipCalibration.standard)
        reset.dispose()
        let trainer = PracticeSession(reader: reader, prefs: prefs, language: "pt", profileURL: file)
        trainer.start(.training)
        precondition(trainer.page == .playground)
        trainer.showProfile()
        trainer.start(.training)
        precondition(trainer.page == .prompt && trainer.phrases.count == 6)
        let trainingIDs = Set(trainer.phrases.map(\.id))
        take(trainer, movement: 0.07, raw: "", update: [.nan])
        precondition(trainer.index == 0)
        for i in 0..<6 {
            precondition(!FileManager.default.fileExists(atPath: file.path))
            take(trainer, movement: 0.07, raw: "", update: Array(repeating: Float(i)/100, count: 768))
        }
        precondition(trainer.page == .profile && PersonalProfile.load(from: file)?.enabled == true)
        precondition(abs(trainer.profile!.delta[0] - 0.025) < 0.0001)
        trainer.toggleProfile()
        precondition(PersonalProfile.load(from: file)?.enabled == false)
        trainer.deleteProfile()
        precondition(trainer.profile == nil && !FileManager.default.fileExists(atPath: file.path))
        trainer.returnToPlayground()
        trainer.start(.assessment)
        precondition(trainingIDs.isDisjoint(with: trainer.phrases.map(\.id)))
        trainer.dispose()
        let pipe = Pipe()
        let wire = Reader(input: pipe.fileHandleForWriting)
        let prompt = "Uma ação."
        let supervised = wire.beginPractice(trainingPrompt: prompt) { _ in }
        supervised.cancel()
        let assessment = wire.beginPractice(assessment: true, trainingPrompt: "Resposta privada") { _ in }
        assessment.cancel()
        wire.applyProfile(nil)
        wire.stop()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let body = try! JSONEncoder().encode(prompt)
        var expected = Data([0, 0, 0, 9, 0, 0, 0, UInt8(body.count)])
        expected.append(body)
        expected.append(contentsOf: [0, 0, 0, 1, 0, 0, 0, 3, 0, 0, 0, 1])
        expected.append(contentsOf: [0, 0, 0, 10, 0, 0, 0, 2, 91, 93])
        precondition(data == expected)
        var example = ReadingTest()
        example.record(prompt: "Não vou.", raw: "não vou", corrected: "nao vou hoje sim")
        precondition(example.summary.raw.wer == "0%" && example.summary.corrected.wer == "150%")
        var result = PracticeReadingResult()
        let payload = Data(#"{"event":"final","id":1,"text":"a caixa","alternatives":["a casa"]}"#.utf8)
        result.consume(try! JSONDecoder().decode(ReaderEvent.self, from: payload))
        precondition(result.assessmentOptions == nil)
        result.consume(.init(event: "boundary"))
        var diagnostic = ReadingTest()
        diagnostic.record(prompt: "A casa.", raw: result.transcript, corrected: result.corrected,
                          alternatives: result.assessmentOptions)
        precondition(diagnostic.summary.raw.wer == "50%" && diagnostic.summary.corrected.wer == "50%")
        precondition(diagnostic.attempts[0].bestAlternativeErrors == 0)
        precondition(diagnostic.attempts[0].correctionDetail.contains("opção exata"))
        diagnostic.record(prompt: "A casa.", raw: "a caixa", corrected: "a caixa", alternatives: [])
        diagnostic.record(prompt: "A casa.", raw: "a caixa", corrected: "a caixa", alternatives: ["a causa"])
        precondition(diagnostic.attempts[1].correctionDetail.contains("não gerou"))
        precondition(diagnostic.attempts[2].correctionDetail.contains("Nenhuma alternativa"))
        result.consume(.init(event: "final", id: 2, text: "azul", alternatives: []))
        precondition(result.assessmentOptions == nil)
        result.consume(.init(event: "reset"))
        precondition(result.assessmentOptions == nil)
        print("Calibração, treino, perfil, correção e avaliação verificados.")
    }
}
