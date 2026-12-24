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

        func take(_ session: PracticeSession, movement: Double, raw: String, suggestion: String? = nil) {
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
            session.receive(.init(event: "final", id: 1, text: raw, suggestion: suggestion))
            precondition(!session.busy)
        }
        let session = PracticeSession(reader: reader, prefs: prefs, language: "pt")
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
            let test = PracticeSession(reader: reader, prefs: prefs, language: "pt")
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
        let reset = PracticeSession(reader: reader, prefs: prefs, language: "pt")
        reset.resetCalibration()
        precondition(!reset.calibrated && LipCalibration.threshold(in: prefs) == LipCalibration.standard)
        reset.dispose()
        var example = ReadingTest()
        example.record(prompt: "Não vou.", raw: "não vou", corrected: "nao vou hoje sim")
        precondition(example.summary.raw.wer == "0%" && example.summary.corrected.wer == "150%")
        print("Calibração, correção, avaliação e restauração verificadas.")
    }
}
