import AVFoundation
import Combine

protocol PracticeSubmitting {
    var configured: Bool { get }
    func send(_ items: [(PracticePhrase, PracticeClip)]) async throws
}

extension PracticeUpload: PracticeSubmitting {}

/// Playground is local. Each prompted clip requires a separate confirmed hold,
/// and the set is submitted only once all six match and the last key is up.
final class PracticeSession: ObservableObject {
    enum Page: Equatable { case playground, prompt, complete, transfer, finished, calibrated, report, profile }
    enum Activity: String {
        case practice = "Prática"
        case calibration = "Calibração pessoal"
        case assessment = "Teste de precisão"
        case training = "Treino pessoal"
    }

    @Published private(set) var activity = Activity.practice
    @Published private(set) var calibrated = false
    private var calibration = LipCalibration()
    private var training = PersonalTraining()
    private let profileURL: URL
    @Published private(set) var profile: PersonalProfile?
    var supportsPersonalization: Bool { script.language == "pt-BR" }
    private var faceFrames = 0
    @Published private(set) var test = ReadingTest()
    private(set) var previousScore: ReadingTest.Summary?
    private var scoreKey: String { "pt.test.v1." + (experimentalPortuguese ? "vsr" : "flare") }
    var hasContext: Bool { experimentalPortuguese }
    typealias Take = (phrase: PracticePhrase, clip: PracticeClip)
    private let uploader: PracticeSubmitting
    private static let practiceIDs = "lastPracticePromptIDs"
    private static let trainingIDs = "lastTrainingPromptIDs"
    private let prefs: UserDefaults
    private lazy var camera = Camera()
    private let deviceID: String?
    private let recorder: PracticeRecorder
    private let reader: Reader
    private let script: PracticeScript
    private let experimentalPortuguese: Bool
    private var reading: PracticeReading?
    private var result = PracticeReadingResult()
    private var onset: CaptureOnset?
    private var pendingClip: PracticeClip?
    private var errors: AnyCancellable?
    private var upload: Task<Void,Never>?
    private var disposed = false
    private var hasRecordedFrame = false
    private var holdConfirmed = false
    private var watchdog: DispatchWorkItem?
    private var pressedAt: Double = 0
    private var promptSince: Double = 0
    var onCue: ((CaptureCue?) -> Void)?
    var onFinish: (() -> Void)?
    var onClose: (() -> Void)?
    var onPermissions: (() -> Void)?
    /// Reads the running app's current permissions without prompting.
    var inspectAccess: (() -> SetupAccess?)?
    var onRestart: (() -> Void)?
    @Published private(set) var page = Page.playground
    @Published private(set) var phrases: [PracticePhrase]
    @Published private(set) var index = 0
    @Published var cue: CaptureCue?
    @Published var pose = LipPose.rest
    @Published var processing = false
    @Published var needsRelease = false
    @Published var readerReady = false
    @Published var readerFailed = false
    @Published var transcript = ""
    @Published var matched = false
    @Published private(set) var accepted: [Take] = []
    @Published private(set) var sending = false
    @Published var message = ""
    @Published private(set) var setupAccess = SetupAccess(needsAccessibility: true, camera: .notDetermined)
    @Published private(set) var showAccessRecovery = false
    var needsPermission: Bool { setupAccess.step != .ready }

    var phrase: PracticePhrase { phrases[index] }
    var active: Bool { cue != nil }
    var busy: Bool { active || processing || needsRelease }
    var recordsClip: Bool { !disposed && page == .prompt && activity == .practice && uploader.configured }

    var practiceNotice: String {
        if activity == .training {
            return "Treino local. Se errar a frase, pressione Esc antes de soltar a tecla. Cancelar descarta o treino em andamento."
        }
        if activity == .calibration {
            return "Apenas a sensibilidade aos seus movimentos será salva neste Mac. Nenhum vídeo será gravado."
        }
        if activity == .assessment {
            return "Uma tentativa por frase. O teste salva os totais e se o perfil estava ativo."
        }
        if !uploader.configured {
            if script.language == "en" {
                return "O leitor instalado reconhece inglês. A prática fica neste Mac."
            }
            if experimentalPortuguese {
                return "Leitura experimental em português. Confira o texto. A prática fica neste Mac."
            }
            return "O compartilhamento não está disponível. A prática fica neste Mac."
        }
        if page == .playground {
            return "A prática opcional envia seis clipes silenciosos da boca ao FaleMenos para treinamento."
        }
        return "Depois que as seis frases conferirem, o FaleMenos envia os clipes para treinamento. Pule para descartá-los."
    }

    init(deviceID: String? = nil, reader: Reader, prefs: UserDefaults = .standard,
         language: String = Reader.bundledLanguage,
         profileURL: URL = PersonalProfile.location,
         uploader: PracticeSubmitting = PracticeUpload(), recorder: PracticeRecorder = PracticeRecorder()) {
        self.deviceID = deviceID
        self.reader = reader
        self.profileURL = profileURL
        profile = language == "pt" ? PersonalProfile.load(from: profileURL) : nil
        self.prefs = prefs
        calibrated = prefs.object(forKey: LipCalibration.key) != nil
        self.uploader = uploader
        self.recorder = recorder
        experimentalPortuguese = language == "pt"
        script = PracticeScript.forLanguage(language)
        phrases = Self.freshPrompts(prefs, script: script)
        recorder.onTracking = { [weak self] ok, hint in
            guard let self, self.active else { return }
            self.message = ok ? "" : hint
            if !ok { self.signal(.position) }
            else if self.cue == .position {
                self.signal(self.hasRecordedFrame && self.holdConfirmed ? .recording : .finding)
            }
        }
        recorder.onFirstFrame = { [weak self] in
            guard let self, self.active else { return }
            self.hasRecordedFrame = true
            if self.holdConfirmed { self.signal(.recording) }
        }
        recorder.onPose = { [weak self] pose in
            guard let self, self.active else { return }
            self.pose = pose
        }
        recorder.onComplete = { [weak self] outcome in
            guard let self, !self.disposed, self.active || self.processing else {
                if case .success(let clip) = outcome { Self.discard(clip) }
                return
            }
            switch outcome {
            case .success(let clip):
                guard self.recordsClip, self.holdConfirmed, self.pendingClip == nil else { Self.discard(clip); return }
                self.pendingClip = clip
                // The recorder may reach its ten-second limit before key-up.
                if self.active { self.endCapture(automatic: true) }
                self.resolve()
            case .failure(let error):
                self.fail(error.localizedDescription)
            }
        }
    }

    // Avoid repeating the last set from either mode of the previous release. No
    // participant identity, transcript or recording is needed to vary them.
    private static func freshPrompts(_ prefs: UserDefaults, script: PracticeScript) -> [PracticePhrase] {
        let recent = [practiceIDs, trainingIDs].flatMap { (prefs.stringArray(forKey: $0) ?? []).suffix(6) }
        return script.session(Set(recent))
    }

    func returnToPlayground() {
        guard !disposed, !busy, page == .calibrated || page == .report || page == .profile else { return }
        test = ReadingTest()
        previousScore = nil
        calibration = LipCalibration()
        index = 0
        phrases = Self.freshPrompts(prefs, script: script)
        activity = .practice
        clearFeedback()
        page = .playground
    }

    func resetCalibration() {
        guard !disposed, !busy, page == .playground else { return }
        prefs.removeObject(forKey: LipCalibration.key)
        reader.applyCalibration(LipCalibration.standard)
        calibrated = false
        message = "Sensibilidade padrão restaurada."
    }

    func showProfile() {
        guard !disposed, !busy, page == .playground, hasContext else { return }
        clearFeedback()
        page = .profile
    }

    func toggleProfile() {
        guard !disposed, !busy, page == .profile, var value = profile else { return }
        value.enabled.toggle()
        saveProfile(value)
    }

    private func saveProfile(_ value: PersonalProfile) {
        do {
            try value.save(to: profileURL)
            profile = value
            reader.applyProfile(value)
            message = value.enabled ? "Perfil ativo. Use o teste para comparar." : "O leitor voltou ao padrão."
        } catch { message = "Não foi possível salvar o perfil neste Mac." }
    }

    func deleteProfile() {
        guard !disposed, !busy, page == .profile, profile != nil else { return }
        do {
            if FileManager.default.fileExists(atPath: profileURL.path) {
                try FileManager.default.removeItem(at: profileURL)
            }
            reader.applyProfile(nil)
            profile = nil
            message = "Perfil apagado. O leitor voltou ao padrão."
        } catch { message = "Não foi possível apagar o perfil." }
    }

    func start(_ mode: Activity = .practice) {
        guard !disposed, !busy, page == (mode == .training ? .profile : .playground) else { return }
        guard mode == .practice || supportsPersonalization else { return }
        activity = mode
        switch mode {
        case .training:
            guard hasContext else { return }
            training = PersonalTraining()
            index = 0
            phrases = ["p02", "v04", "p06", "v08", "p15", "v12"].compactMap { id in
                script.all.first { $0.id == id }
            }
        case .practice:
            prefs.set(phrases.map(\.id), forKey: Self.practiceIDs)
            prefs.removeObject(forKey: Self.trainingIDs)
        case .calibration, .assessment:
            let ids = mode == .calibration ? ["a01", "p03", "v01", "n07", "c04", "p09"]
                                           : ["a02", "p11", "v03", "n08", "c02", "v11"]
            phrases = ids.compactMap { id in script.all.first { $0.id == id } }
        }
        clearFeedback()
        promptSince = ProcessInfo.processInfo.systemUptime
        page = .prompt
    }

    func skip() {
        guard !disposed, !sending, page == .prompt || page == .transfer else { return }
        dispose()
        onClose?()
    }

    /// Publish the entire snapshot. Two consecutive steps can both need access.
    /// The camera remains idle until an explicit press in the foreground window.
    @discardableResult
    func refreshAccess(recheck: Bool = false) -> SetupAccess? {
        guard !disposed, !busy, !sending, page == .playground || page == .prompt,
              let access = inspectAccess?() else { return nil }
        let previous = setupAccess
        if previous != access {
            setupAccess = access
            message = needsPermission ? access.instruction : ""
        }
        if previous.step != access.step {
            showAccessRecovery = false
        } else if recheck && access.opensSettings {
            showAccessRecovery = true
        }
        return access
    }

    private func prepareCamera() {
        guard errors == nil else { return }
        if let deviceID { camera.select(deviceID) }
        errors = camera.$error.compactMap { $0 }.receive(on:DispatchQueue.main).sink { [weak self] error in
            guard let self, self.active, self.camera.error == error else { return }
            self.fail(error)
        }
    }

    func updateReader(ready: Bool, failed: Bool) {
        readerReady = ready
        readerFailed = failed
        if failed { cancelTake() }
        if ready && cue == .warming { startCamera() }
    }

    // Only Right Option down in the focused practice window may start capture.
    func press(at time: Double) {
        guard !disposed, page == .playground || page == .prompt, !busy, !readerFailed,
              time >= promptSince else { return }
        guard !needsPermission, AVCaptureDevice.authorizationStatus(for:.video) == .authorized else {
            onPermissions?()
            return
        }
        clearFeedback()
        pressedAt = time
        hasRecordedFrame = false
        holdConfirmed = false
        if readerReady { startCamera() }
        else {
            signal(.warming)
            timeout(after: 30, message: "O leitor ainda está iniciando. Tente de novo em instantes.")
        }
    }

    private func startCamera() {
        guard !disposed else { return }
        prepareCamera()
        signal(.starting)
        let take = reader.beginPractice(assessment: page == .prompt && activity == .assessment && hasContext,
                                        trainingPrompt: activity == .training && page == .prompt ? phrase.text : nil) {
            [weak self] event in self?.receive(event)
        }
        reading = take
        // A tap, chord or stale key down must not create a training file.
        if !recordsClip || holdConfirmed { recorder.begin(captureClip: recordsClip) }
        // An old camera callback cannot feed a later take. Both consumers see
        // the same ordered, post-key-down frames, including the hold buffer.
        let gate = CaptureOnset(pressedAt: pressedAt) { [weak recorder] data, stamp, early in
            take.frame(data, timestampUS: stamp, onset: early)
            recorder?.ingest(data, timestampUS: stamp)
        }
        onset = gate
        if holdConfirmed { gate.confirm() }
        camera.onJPEG = { [weak gate] data, stamp in _ = gate?.receive(data, timestampUS: stamp) }
        camera.start()
        watchdog?.cancel()
        if page == .prompt {
            timeout(after: 16, message: "A câmera parou de responder. Tente de novo.")
        }
    }

    private func timeout(after seconds: Double, message: String) {
        watchdog?.cancel()
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.active || self.processing else { return }
            self.fail(message)
        }
        watchdog = task
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: task)
    }

    private func signal(_ state: CaptureCue) {
        guard cue != state else { return }
        cue = state
        onCue?(state)
    }

    func confirmHold() {
        guard active, !holdConfirmed else { return }
        holdConfirmed = true
        if recordsClip && onset != nil { recorder.begin(captureClip: true) }
        onset?.confirm()
        if hasRecordedFrame && cue != .position { signal(.recording) }
    }

    func release() {
        let wasHeld = needsRelease
        needsRelease = false
        guard active else {
            if wasHeld && processing && recordsClip { resolve() }
            return
        }
        if cue == .warming || !holdConfirmed { cancelTake(); return }
        endCapture(automatic: false)
    }

    func receive(_ event: ReaderEvent) {
        guard !disposed, active || processing else { return }
        if event.event == "face", event.found == true, page == .prompt {
            faceFrames += 1
            if activity == .calibration, let movement = event.movement { calibration.observe(movement) }
            return
        }
        guard ["partial", "pending", "final", "boundary", "reset"].contains(event.event) else { return }
        result.consume(event)
        if page == .playground {
            let complete = processing && result.complete
            reader.preview(reader.useContext && complete ? result.corrected : result.caption) { [weak self] caption in
                guard let self, !self.disposed, self.active || self.processing else { return }
                self.transcript = caption
                if complete {
                    self.finishReading()
                    self.message = caption.isEmpty ? "Não consegui ler isso." : ""
                }
            }
            return
        }
        // A natural pause ends one guided phrase. A partial guess never passes.
        if page == .prompt, activity == .practice, active, holdConfirmed, result.endedPhrase {
            endCapture(automatic: true)
        }
        resolve()
    }

    private func endCapture(automatic: Bool) {
        guard active else { return }
        needsRelease = automatic
        processing = true
        onFinish?()
        stopCamera()
        reading?.finish()
        if !recordsClip { recorder.cancel() }
        else if pendingClip == nil { recorder.finish() }
        timeout(after: 20, message: "Não consegui terminar de ler. Tente de novo.")
    }

    // If enabled, clip encoding can finish before or after recognition.
    private func resolve() {
        guard page == .prompt, processing, result.complete, !recordsClip || pendingClip != nil else { return }
        // Wait for a physical key-up. Skip, Escape and lost focus can still
        // invalidate the last clip while the user is holding Right Option.
        if recordsClip && index == phrases.count - 1 && needsRelease {
            watchdog?.cancel()
            return
        }
        if activity != .practice {
            resolvePersonalTake()
            return
        }
        let clip = pendingClip
        pendingClip = nil
        // Match only the reader's original words. Punctuation is for the
        // participant's feedback and never contributes to a training label.
        let words = result.transcript
        guard PracticeMatch.matches(words, phrase: phrase, language: script.language) else {
            if let clip { Self.discard(clip) }
            reader.preview(words) { [weak self] caption in
                guard let self, !self.disposed, self.processing else { return }
                self.finishReading()
                self.transcript = caption
                self.message = caption.isEmpty ? "Não consegui ler isso." : "Li “\(caption)”"
            }
            return
        }
        finishReading()
        message = ""
        if let clip { accepted.append((phrase, clip)) }
        matched = true
        transcript = ""
        if index + 1 < phrases.count {
            promptSince = ProcessInfo.processInfo.systemUptime
            index += 1
        } else if recordsClip {
            page = .transfer
            sendSet()
        } else { page = .complete }
    }

    private func resolvePersonalTake() {
        let enoughFrames = faceFrames >= 12
        let raw = result.transcript
        let corrected = result.corrected
        let options = result.assessmentOptions
        let update = result.trainingUpdate
        finishReading()
        guard enoughFrames else {
            message = "Mantenha o rosto no enquadramento e tente de novo."
            return
        }
        if activity == .calibration {
            guard calibration.accept() else {
                message = "Movimento insuficiente. Diga a frase inteira e solte a tecla."
                return
            }
        }
        if activity == .assessment {
            test.record(prompt: phrase.text, raw: raw, corrected: corrected, alternatives: options)
        }
        if activity == .training && !training.add(update) {
            message = "Diga a frase inteira sem pausas longas e tente de novo."
            return
        }
        message = ""
        if index + 1 < phrases.count {
            promptSince = ProcessInfo.processInfo.systemUptime
            index += 1
        } else if activity == .training, let value = training.profile {
            training = PersonalTraining()
            saveProfile(value)
            page = .profile
        } else if activity == .assessment {
            if let data = prefs.data(forKey: scoreKey) {
                previousScore = try? JSONDecoder().decode(ReadingTest.Summary.self, from: data)
            }
            var summary = test.summary
            summary.personalized = hasContext ? profile?.enabled == true : nil
            if let data = try? JSONEncoder().encode(summary) { prefs.set(data, forKey: scoreKey) }
            page = .report
        } else if let value = calibration.threshold {
            prefs.set(value, forKey: LipCalibration.key)
            reader.applyCalibration(value)
            calibrated = true
            page = .calibrated
        }
    }

    private func stopCamera() {
        onset?.discard()
        if onset != nil {
            camera.onJPEG = nil
            camera.stop()
            onset = nil
        }
        cue = nil
        onCue?(nil)
        pose = .rest
    }

    private func finishReading() {
        watchdog?.cancel()
        reading?.cancel()
        reading = nil
        holdConfirmed = false
        hasRecordedFrame = false
        result = PracticeReadingResult()
        processing = false
    }

    private func clearFeedback() {
        calibration.discardTake()
        faceFrames = 0
        if !needsPermission { message = "" }
        transcript = ""
        matched = false
    }

    private func fail(_ reason: String) {
        let held = active || needsRelease
        cancelTake()
        needsRelease = held
        message = reason
    }

    func cancelTake() {
        needsRelease = false
        guard active || processing else { return }
        if active { stopCamera() }
        recorder.cancel()
        finishReading()
        if let pendingClip { Self.discard(pendingClip) }
        pendingClip = nil
        clearFeedback()
    }

    func retryUpload() {
        guard !message.isEmpty else { return }
        sendSet()
    }

    private func sendSet() {
        guard !disposed, !busy, !sending, page == .transfer, uploader.configured,
              accepted.count == 6, accepted.map({ $0.phrase }) == phrases else { return }
        let clips = accepted
        message = ""
        sending = true
        upload = Task { @MainActor [weak self,uploader] in
            do {
                try Task.checkCancellation()
                try await uploader.send(clips)
                guard let self, !self.disposed else { return }
                self.clearFiles()
                self.page = .finished
            } catch {
                guard let self, !self.disposed else { return }
                self.message = error.localizedDescription
            }
            self?.sending = false
            self?.upload = nil
        }
    }

    func dispose() {
        guard !disposed else { return }
        disposed = true
        training = PersonalTraining()
        cancelTake()
        recorder.cancel()
        upload?.cancel()
        sending = false
        clearFiles()
    }

    private static func discard(_ clip: PracticeClip) {
        try? FileManager.default.removeItem(at: clip.url)
    }

    private func clearFiles() {
        for take in accepted { Self.discard(take.clip) }
        accepted = []
        transcript = ""
        message = ""
    }
}
