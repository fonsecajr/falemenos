import AppKit
import AVFoundation
import Combine
import UniformTypeIdentifiers

@main
@MainActor
final class ShiuApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let studio = Studio()
    private let shortcut = CaptureShortcut()
    private let paste = AutoPaste()
    private lazy var hud = NotchHost()
    private var status: NSStatusItem!
    private var watches = Set<AnyCancellable>()
    private var started = false
    private var holding = false
    private var seenFace = false {
        didSet {
            if started && oldValue != seenFace {
                updateIcon()
            }
        }
    }
    private var practice: PracticeWindow?
    private var practicePress = false
    private var waitingForReader: Bool?
    private var arming = false
    private var lastSeen = 0.0
    private var lastFrame = 0.0
    private var withdrawing = false
    private var session = 0
    private var waiting = false
    private var acknowledged = false
    private var accepting = false
    private var delivery = TextDelivery.copy
    private var hints: DictationHints?
    private var rejected = false
    private var editor: DictationEditor?
    private var demo = false
    private var cleanup: DispatchWorkItem?

    private var lastBoard = 0
    private var replayEnd=0.0
    private var startedAt=0.0
    private var replayMotion=[SIMD3<Double>]()
    private var checkedReady = false
    private var pendingRight:Bool { !shortcut.isRegistered }
    private var requestedAccess=false
    private var requestedCamera=false
    private let sounds = DropSounds()
    private let haptics = TrackpadHaptics()
    private var soundEnabled:Bool { prefs.bool(forKey:"soundEffects") }
    private var replayMode:Bool { CommandLine.arguments.contains("--replay") }
    private var lastSetup = ""
    private var previousTitle = ""
    private let prefs = UserDefaults.standard
    private var testDir: URL? {
        guard let i=CommandLine.arguments.firstIndex(of:"--check"),CommandLine.arguments.count>i+1 else { return nil }
        return URL(fileURLWithPath:CommandLine.arguments[i+1])
    }
    static func main() {
        let app=NSApplication.shared
        let delegate=ShiuApp()
        app.setActivationPolicy(.accessory)
        app.delegate=delegate
        withExtendedLifetime(delegate) { app.run() }
    }
    func applicationDidFinishLaunching(_ note:Notification) {
        prefs.register(defaults:["pasteOnRelease":true,"soundEffects":true,"trackpadHaptics":true])
        haptics.enabled=prefs.bool(forKey:"trackpadHaptics")
        status=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        let menu=NSMenu()
        menu.delegate=self
        status.menu=menu
        if !replayMode { PracticeRecorder.removeStaleFiles() }
        shortcut.onArm={ [weak self] time in self?.arm(at:time) }
        shortcut.onDisarm={ [weak self] in self?.disarm() }
        shortcut.onStart={ [weak self] handsFree in
            guard let self, self.editor?.window.isKeyWindow != true else {return false}
            if self.practicePress {
                // Guided takes are always hold-to-record, never hands-free.
                guard !handsFree, let practice=self.practice, practice.window.isKeyWindow,
                      practice.session.active else {return false}
                self.haptics.begin()
                practice.session.confirmHold()
                return true
            }
            self.press(handsFree:handsFree)
            return self.waitingForReader != nil || (self.holding && self.started)
        }
        shortcut.onUp={ [weak self] in
            guard let self else {return}
            if self.practicePress {
                self.practicePress=false
                self.practice?.session.release()
            } else if self.waitingForReader != nil { self.cancel() }
            else { self.release() }
        }
        shortcut.onCancel={ [weak self] in
            guard let self else {return}
            if self.practicePress { self.disarm() }
            else if self.holding || self.waitingForReader != nil { self.cancel() }
        }
        shortcut.onEscape={ [weak self] in self?.cancelByUser() ?? false }
        studio.onFirstFrame={ [weak self] in
            guard let self,self.arming || self.holding,!self.seenFace else {return}
            self.hud.signal(.finding)
        }
        if !replayMode { shortcut.start() }
        Timer.publish(every:1.25,on:.main,in:.common).autoconnect().sink { [weak self] _ in
            guard let self,!self.replayMode else{return}
            self.shortcut.checkConnection()
            if self.started || self.practice?.session.active == true { self.hud.checkCaptureVisibility() }
            if self.holding { self.checkTracking() }
            if let window=self.practice, window.window.isVisible {
                self.refreshPracticeAccess()
                return
            }
            guard !self.started,!self.waiting,!self.arming,self.waitingForReader==nil,self.studio.ready else{return}
            self.refreshSetup()
        }.store(in:&watches)
        updateIcon()
        studio.onEvent={ [weak self] event in self?.handle(event) }
        studio.onReplayEnd={ [weak self] in self?.endDemo() }
        studio.$warning.filter{!$0.isEmpty}.sink { [weak self] message in
            guard let self else {return}
            if self.started && !self.studio.live || self.arming || self.waitingForReader != nil { self.cancel() }
            if self.practice?.window.isKeyWindow == true {return}
            self.hud.display(message,tone:.warning,seconds:6)
        }.store(in:&watches)
        let center=NSWorkspace.shared.notificationCenter
        for notification in [NSWorkspace.willSleepNotification,NSWorkspace.sessionDidResignActiveNotification,NSWorkspace.screensDidSleepNotification] {
            center.publisher(for:notification).receive(on:DispatchQueue.main).sink { [weak self] _ in self?.cancel() }.store(in:&watches)
        }
        if let id=prefs.string(forKey:"device") {studio.camera.select(id)}
        let firstRun = !prefs.bool(forKey:"practiceIntroduced")
        studio.reader.usePunctuation = prefs.automaticPunctuation
        studio.boot()
        if !replayMode && testDir == nil && (firstRun || !permissionsReady || CommandLine.arguments.contains("--practice")) {
            openPractice()
        } else {
            hud.display("Shiu","Preparando…",tone:.busy)
        }
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        refreshPracticeAccess()
    }

    func applicationWillTerminate(_ note:Notification) {
        practice?.session.dispose()
        cancel()
        shortcut.stop()
        studio.shutdown()
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {
        if let editor { editor.show() }
        else if let practice { practice.show() }
        else if !started && !waiting && (!prefs.bool(forKey:"practiceIntroduced") || !permissionsReady) { openPractice() }
        else if !started && !waiting { hint() }
        return false
    }
    private func updateIcon() {
        // Match the notch’s ready cue, including when tracking is lost.
        let recording = (started && seenFace) || practice?.session.cue == .recording
        let readingVideo = started && demo
        status.button?.image = ShiuMark.image(active: recording || readingVideo)
        status.button?.setAccessibilityLabel(readingVideo ? "Shiu lendo vídeo" :
                                             recording ? "Shiu gravando" : "Shiu")
        status.button?.toolTip=pendingRight ? "Shiu · Configure a tecla Option direita" :
            shortcut.locked ? "Shiu · Toque na tecla Option direita para finalizar" : "Shiu · Segure ou toque duas vezes na tecla Option direita"
    }
    private var needsCamera:Bool { AVCaptureDevice.authorizationStatus(for:.video) != .authorized }
    private var needsAX:Bool { !paste.trusted }
    private var setupAccess: SetupAccess {
        let accessibility = needsAX
        let reconnect = pendingRight && !accessibility
        let input = reconnect && !CGPreflightListenEventAccess()
        return SetupAccess(needsAccessibility: accessibility, camera: AVCaptureDevice.authorizationStatus(for:.video),
                           needsInputMonitoring: input, needsShortcutRetry: reconnect && !input)
    }
    private var permissionsReady: Bool { setupAccess.step == .ready }

    // System Settings usually owns focus when access changes. Observe without
    // prompting or opening the camera, and leave in-flight gestures alone.
    private func refreshPracticeAccess() {
        practice?.session.refreshAccess()
    }

    private func inspectPracticeAccess() -> SetupAccess? {
        guard !replayMode, !started, !waiting, !arming,
              waitingForReader == nil, !practicePress else { return nil }
        shortcut.start()
        let access = setupAccess
        if practice?.session.setupAccess != access { updateIcon() }
        return access
    }

    private func refreshSetup(force:Bool=false) {
        guard !replayMode else{return}
        shortcut.start()
        let state="Right Option \(shortcut.isRegistered ? "registered" : "disconnected") · Accessibility \(paste.trusted) · Camera \(AVCaptureDevice.authorizationStatus(for:.video).rawValue)"
        guard state != lastSetup || force else{return}
        lastSetup=state
        if let d=testDir {
            try? state.write(to:d.appendingPathComponent("live-status.txt"),atomically:true,encoding:.utf8)
        }
        updateIcon()
        guard practice == nil,!arming,waitingForReader == nil,!started else {return}
        hint()
    }
    private func hint() {
        if replayMode {hud.display("Shiu","Prévia do vídeo",seconds:2);return}
        if needsAX {
            hud.display("Ative o Shiu em Privacidade e Segurança",SetupAccess.controlPane,tone:.warning,seconds:6)
        } else if pendingRight {
            hud.display(shortcut.error ?? "Option direita desconectada","Verifique o menu do Shiu",tone:.warning,seconds:6)
        } else if needsCamera {
            hud.display("Option direita conectada","Permita o acesso à câmera no menu do Shiu",seconds:5)
        } else {
            hud.display("Segure a tecla Option direita","Toque duas vezes para mãos livres · Esc para cancelar", seconds:4)
        }
    }
    private func arm(at time:Double) {
        guard editor?.window.isKeyWindow != true else {return}
        haptics.reset()
        if let practice, practice.window.isKeyWindow {
            practicePress=true
            guard !started, !waiting, waitingForReader == nil else { return }
            practice.session.press(at:time)
            return
        }
        guard !started, !needsAX, !needsCamera else {return}
        // An unfocused practice window must yield the reader to dictation.
        if practice?.session.processing == true { practice?.session.cancelTake() }
        arming=true
        seenFace=false
        if studio.ready {
            studio.prepareCapture(at:time)
            hud.beginCapture(cue:.starting)
        } else {
            hud.beginCapture(cue:.warming)
        }
    }
    private func disarm() {
        if practicePress {
            practicePress=false
            // A new press is ignored while the previous take is encoding.
            // Disarming that press must not cancel the previous take.
            if let session=practice?.session {
                if session.active || session.needsRelease { session.cancelTake() }
            }
        } else if arming {
            arming=false
            studio.discardPreparation()
            hud.hide()
        }
    }
    private func press(handsFree:Bool) {
        arming=false
        if needsAX || needsCamera {
            studio.discardPreparation()
            hud.hide()
            hint()
            if !needsAX && needsCamera && AVCaptureDevice.authorizationStatus(for:.video) == .notDetermined {allowCamera()}
            return
        }
        if started { if !holding { cancel() };return }
        if !studio.ready {
            waitingForReader=handsFree
            hud.beginCapture(handsFree:handsFree,cue:.warming)
            if studio.failed { studio.restart() }
            return
        }
        waitingForReader=nil
        begin(handsFree:handsFree)
        haptics.begin()
        holding=true
        lastSeen=0
        lastFrame=startedAt
        hud.beginCapture(handsFree:handsFree,cue:studio.hasFirstFrame ? .finding : .starting)
        studio.toggle()
        if !studio.live { cancel() }
    }
    private func checkTracking() {
        let now=ProcessInfo.processInfo.systemUptime
        if now-lastFrame > 5 {
            cancel()
            hud.display("Câmera indisponível","Solte e segure a tecla Option direita para tentar de novo",tone:.warning,seconds:3)
        } else if now-lastFrame > 1 && seenFace {
            seenFace=false
            hud.signal(.finding)
        }
    }
    private func begin(handsFree:Bool=false, video:Bool=false) {
        cleanup?.cancel()
        paste.cancel()
        session+=1
        seenFace=false
        started=true; waiting=false; acknowledged=false; accepting=false;demo=video
        previousTitle=""
        startedAt=ProcessInfo.processInfo.systemUptime
        hud.track()
        rejected = false
        delivery = video ? .copy : TextDelivery.current(prefs)
        if delivery == .direct { paste.captureTarget() }
        hints = !video && Reader.bundledLanguage == "pt" ? DictationHints(prefs) : nil
        studio.clear(hints: hints)
        updateIcon()
        // Hands-free sessions run until stopped, interrupted or cancelled.
        if handsFree { cleanup=nil;return }
        let token=session
        let task=DispatchWorkItem { [weak self] in
            guard let self,self.session==token,self.started else {return}
            self.cancel()
            self.hud.display("Captura interrompida","Segure o atalho de novo",seconds:2)
        }
        cleanup=task
        DispatchQueue.main.asyncAfter(deadline:.now()+120,execute:task)
    }
    private func release() {
        guard holding,started else { return }
        holding=false; started=false; waiting=true
        hud.retract()
        haptics.finish()
        if seenFace && soundEnabled { sounds.close() }
        cleanup?.cancel()
        if delivery != .direct { lastBoard=NSPasteboard.general.changeCount }
        studio.stop(5)
        updateIcon()
        if delivery == .paste { paste.captureTarget() }
        hud.track()
        hud.display(studio.phrases.isEmpty ? "" : previousTitle,tone:.busy)
        let token=session
        DispatchQueue.main.asyncAfter(deadline:.now()+0.40) { [weak self] in
            guard let self,self.session==token,self.waiting else{return}
            let draft=self.studio.phrases.isEmpty ? "" : self.previousTitle
            self.hud.display(draft.isEmpty ? "Finalizando…" : draft,"Refinando · Esc para cancelar",tone:.busy)
        }
        timeout()
    }
    private func timeout() {
        let token=session
        let task=DispatchWorkItem { [weak self] in
            guard let self, self.session==token, self.waiting else {return}
            self.cancel()
            self.hud.display("O leitor demorou demais","Tente novamente",tone:.warning,seconds:3)
        }
        cleanup=task
        DispatchQueue.main.asyncAfter(deadline:.now()+15,execute:task)
    }
    @discardableResult
    private func cancelByUser() -> Bool {
        if let session=practice?.session, session.busy {
            disarm()
            session.cancelTake()
            haptics.cancelled()
            return true
        }
        guard arming || started || waiting || paste.pending || waitingForReader != nil else {return false}
        let liveCapture = !demo || arming || waitingForReader != nil
        cancel()
        if liveCapture { haptics.cancelled() }
        return true
    }
    private func cancel() {
        haptics.reset()
        waitingForReader=nil
        disarm()
        practice?.session.cancelTake()
        shortcut.clearSession()
        session+=1; started=false; holding=false; waiting=false; accepting=false
        cleanup?.cancel();paste.cancel()
        studio.stop(1)
        hints = nil
        previousTitle=""
        hud.track()
        hud.hide()
        updateIcon()
    }
    private func openVideo(_ url:URL) {
        begin(video:true);holding=false
        hud.beginCapture(handsFree:replayMode)
        studio.play(url)
    }
    private func endDemo() {
        if !demo || !started {return}
        hud.retract()
        if replayMode {replayEnd=ProcessInfo.processInfo.systemUptime}
        cleanup?.cancel(); started=false; waiting=true
        updateIcon()
        hud.track()
        hud.display(studio.phrases.isEmpty ? "" : previousTitle,tone:.busy)
        timeout()
    }
    private func handle(_ event: ReaderEvent) {
        switch event.event {
        case "ready":
            practice?.session.updateReader(ready:true,failed:false)
            if let locked=waitingForReader {
                press(handsFree:locked)
            } else if replayMode { hint() } else { refreshSetup(force:true) }
            if let d=testDir,!checkedReady {
                checkedReady=true
                try? (shortcut.combo+" "+(shortcut.error ?? (shortcut.isRegistered ? "registered":"inactive"))+"\n").write(to:d.appendingPathComponent("registration.txt"),atomically:true,encoding:.utf8)
                DispatchQueue.main.asyncAfter(deadline:.now()+0.65) { if self.session == 0 && !self.started && !self.waiting {
                    self.hud.snapshot(d.appendingPathComponent("hint.png"))
                    let info="Metal \(self.hud.pearl.ready) AX \(self.paste.trusted) Camera \(AVCaptureDevice.authorizationStatus(for:.video) == .authorized)"
                    try? info.write(to:d.appendingPathComponent("status.txt"),atomically:true,encoding:.utf8)
                    if !self.replayMode && CommandLine.arguments.contains("--practice") { self.openPractice() }
                } }
                if let i=CommandLine.arguments.firstIndex(of:"--replay"),CommandLine.arguments.count>i+1 {
                    let url=URL(fileURLWithPath:CommandLine.arguments[i+1])
                    DispatchQueue.main.asyncAfter(deadline:.now()+1) { self.openVideo(url) }
                }
            }
        case "reset": accepting=started || waiting
        case "face":
            guard started,accepting else{return}
            if holding {
                let now=ProcessInfo.processInfo.systemUptime
                lastFrame=now
                if studio.found {
                    lastSeen=now
                    if !seenFace {
                        seenFace=true
                        hud.signal(.recording)
                        haptics.ready()
                        if soundEnabled { sounds.open() }
                        if !previousTitle.isEmpty {
                            hud.display(previousTitle,tone:.live)
                        }
                    }
                } else if studio.hasFirstFrame && now-max(startedAt,lastSeen)>0.5 {
                    seenFace=false
                    hud.signal(.position)
                }
            }
            hud.track(x:event.x ?? 0,y:event.y ?? 0,power:event.motion ?? 0)
            if demo,replayMode,let d=testDir {
                replayMotion.append(hud.pearl.target)
                if replayMotion.count==62 {hud.snapshot(d.appendingPathComponent("floating.png"))}
            }
            if !holding && studio.phrases.isEmpty {
                let t = studio.found || ProcessInfo.processInfo.systemUptime-startedAt<0.7 ? "" : "Entre no enquadramento"
                if t != previousTitle || (studio.found && hud.b.tone != .live) {
                    previousTitle=t
                    hud.display(t,tone:studio.found ? .live:.neutral)
                }
            }
        case "boundary":
            guard waiting,accepting else{return}
            acknowledged=true
            if studio.phrases.allSatisfy({$0.done}) {complete()}
        case "pending","partial","final":
            guard accepting, started || waiting else { return }
            if event.rejected == true { rejected = true }
            if waiting && acknowledged && studio.phrases.allSatisfy({$0.done}) { complete();return }
            updateCaption()
        case "exited":
            practice?.session.updateReader(ready:false,failed:true)
            cancel();hud.display("O leitor parou","Reinicie pelo menu do Shiu",tone:.warning,seconds:5)
        default:break
        }
    }
    private func updateCaption() {
        // Keep Studio's recognition results raw for the final whole-message pass.
        // The visible title is also reused on release and after tracking resumes.
        if rejected {
            previousTitle = "Leitura incerta"
            hud.display(previousTitle, "Solte para tentar de novo", tone: .warning)
            return
        }
        if let hints, !hints.favorites.isEmpty {
            previousTitle = studio.phrases.last?.text ?? ""
            hud.display(previousTitle.isEmpty ? "Comparando favoritas…" : previousTitle, tone: .live)
            return
        }
        let token = session
        studio.reader.preview(studio.phrases.last?.text ?? "") { [weak self] caption in
            guard let self, self.session == token, self.accepting, self.started || self.waiting else { return }
            guard !self.rejected else { return }
            let caption = self.hints?.restore(caption) ?? caption
            self.previousTitle = caption
            guard !self.holding || self.seenFace else { return }
            self.hud.display(caption, self.waiting && !self.demo ? "Refinando · Esc para cancelar" : "",
                             tone: self.waiting ? .busy : .live)
        }
    }
    private var capturedWords: String {
        studio.phrases.map(\.text).filter{!$0.isEmpty}.joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines)
    }
    private func complete() {
        guard waiting, accepting else {return}
        accepting=false;cleanup?.cancel()
        if rejected {
            cancel()
            hud.display("Leitura incerta", "Nada inserido · tente novamente", tone: .warning, seconds: 4)
            return
        }
        let text=capturedWords
        if let hints, !hints.favorites.isEmpty {
            // Preserve the exact spelling and punctuation of every saved phrase.
            guard studio.phrases.allSatisfy({ $0.done && hints.favorites.contains($0.text) }) else {
                cancel()
                hud.display("Frase fora da lista", tone: .warning, seconds: 3)
                return
            }
            deliver(text)
            return
        }
        let token=session
        studio.reader.format(text) { [weak self] formatted in
            guard let self, self.session == token, self.waiting else { return }
            self.deliver(self.hints?.restore(formatted) ?? formatted)
        }
    }
    private func deliver(_ text:String) {
        waiting=false
        // The handoff owns any pending text until it completes or is cancelled.
        defer {
            previousTitle = ""
            hints = nil
            studio.clear()
        }
        guard !text.isEmpty else {
            paste.cancel()
            hud.display("Nenhuma frase detectada","Segure a tecla Option direita e aguarde “Fale agora”",seconds:2)
            return
        }
        if demo {
            hud.display(text,"Vídeo",tone:.done,seconds:4)
            if let d=testDir, CommandLine.arguments.contains("--replay") {
                let timing=ProcessInfo.processInfo.systemUptime-replayEnd
                let report="Final after \(timing) s. Decoder: \(studio.phrases.map(\.model))"
                try? report.write(to:d.appendingPathComponent("timing.txt"),atomically:true,encoding:.utf8)
                DispatchQueue.main.asyncAfter(deadline:.now()+0.7) {
                    guard self.demo,!self.started else{return}
                    self.hud.snapshot(d.appendingPathComponent("final.png"))
                    let stats=self.replayMotion.map { "\($0.x) \($0.y) \($0.z)" }.joined(separator:"\n")
                    try? stats.write(to:d.appendingPathComponent("tracking.txt"),atomically:true,encoding:.utf8)
                    try? "Video processed. Clipboard untouched.".write(to:d.appendingPathComponent("replay-success.txt"),atomically:true,encoding:.utf8)
                }
            }
            return
        }
        if delivery == .direct {
            let token = session
            paste.insertDirectly(text) { [weak self] result in
                guard let self, self.session == token else { return }
                self.hud.display(text, result, tone: result == "Digitado" ? .done : .warning, seconds: 4)
            }
            return
        }
        guard NSPasteboard.general.changeCount==lastBoard else {
            paste.cancel()
            hud.display(text,"Área de transferência alterada · cópia ignorada",tone:.warning,seconds:4)
            return
        }
        let token=session
        paste.deliver(text,paste:delivery == .paste) { [weak self] result in
            guard let self,self.session==token else{return}
            let msg=self.delivery == .paste && !self.paste.trusted && result.hasPrefix("Copiado") ? "Copiado · permita a colagem em Privacidade e Segurança" : result
            self.hud.display(text,msg,tone:.done,seconds:2.8)
        }
    }
}

extension ShiuApp {
    @discardableResult
    private func item(_ menu:NSMenu,_ title:String,_ action:Selector?=nil,checked:Bool=false,value:String?=nil)-> NSMenuItem {
        let entry=NSMenuItem(title:title,action:action,keyEquivalent:"")
        entry.target=self;entry.state=checked ? .on:.off;entry.representedObject=value
        menu.addItem(entry)
        return entry
    }
    private func submenu(_ menu:NSMenu,_ title:String)->NSMenu {
        let nested=NSMenu(title:title)
        item(menu,title).submenu=nested
        return nested
    }
    func menuNeedsUpdate(_ menu:NSMenu) {
        menu.removeAllItems()
        let version = Bundle.main.object(forInfoDictionaryKey: "ShiuDisplayVersion") as? String
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        item(menu,version.map { "Shiu  \($0)" } ?? "Shiu")
        switch Reader.bundledLanguage {
        case "pt": item(menu, "Leitura labial em português · uso não comercial")
        case "pt-BR": item(menu, "Leitura labial em português do Brasil")
        default: item(menu, "Leitura labial em inglês")
        }
        if started || waiting || paste.pending {
            if shortcut.locked && started {
                item(menu,"Toque na tecla Option direita para finalizar")
                item(menu,"Finalizar transcrição",#selector(finishHandsFree))
            }
            item(menu,"Cancelar · Esc",#selector(abortCapture))
        } else if studio.failed {
            item(menu,"Reiniciar leitor",#selector(restartReader))
        } else if !studio.ready {
            item(menu,"Preparando…")
        } else if needsAX {
            item(menu,setupAccess.action + "…",#selector(permission))
        } else if pendingRight {
            if !CGPreflightListenEventAccess() {item(menu,"Ativar Monitoração de Entrada…",#selector(permission))}
            item(menu,"Tentar a tecla Option direita de novo",#selector(retrySetup))
        } else {
            item(menu,needsCamera ? "Option direita conectada" : "Segure a tecla Option direita para ditar",#selector(showHint))
        }
        if !started && !waiting && !pendingRight && !needsCamera && !needsAX {
            item(menu,"Toque duas vezes para mãos livres",#selector(showHint))
        }
        if !started && !waiting && !arming && waitingForReader == nil {
            item(menu,"Teste livre e prática…",#selector(openPractice))
        }
        if let e=shortcut.error { item(menu,e) }
        if !studio.warning.isEmpty {item(menu,studio.warning)}
        if needsCamera { item(menu,"Permitir acesso à câmera…",#selector(allowCamera)) }
        if needsAX || pendingRight {
            item(menu,"Mostrar o app instalado no Finder",#selector(revealApp))
        }
        menu.addItem(.separator())
        item(menu,"Efeitos sonoros",#selector(toggleSound),checked:soundEnabled)
        item(menu,"Resposta tátil do trackpad",#selector(toggleHaptics),checked:haptics.enabled)
            .toolTip="Um toque quando estiver pronto, um ao terminar e dois ao cancelar. Apoie um dedo em um trackpad Force Touch."
        item(menu,"Pontuação automática",canChangePunctuation ? #selector(togglePunctuation) : nil,checked:prefs.automaticPunctuation)
            .toolTip="Adiciona maiúsculas e pontuação às legendas ao vivo e ao ditado concluído neste Mac."
        if Reader.bundledLanguage == "pt" {
            item(menu,"Correção contextual",canChangePunctuation ? #selector(toggleContext) : nil,checked:studio.reader.useContext)
                .toolTip="Escolhe entre leituras próximas em português ao finalizar o ditado. Pode trocar uma palavra."
        }
        let editable = canChangePunctuation && !paste.pending && editor == nil
        if Reader.bundledLanguage == "pt" {
            let favorites = prefs.stringArray(forKey: DictationList.favorites.key) ?? []
            let only = !favorites.isEmpty && prefs.bool(forKey: DictationHints.onlyKey)
            menu.addItem(.separator())
            item(menu, "Frases favoritas…", editable || editor?.list == .favorites ? #selector(editFavorites) : nil)
            item(menu, "Somente favoritas", editable && !favorites.isEmpty ? #selector(toggleFavorites) : nil,
                 checked: only).toolTip = "Aceita apenas as frases salvas. Leituras incertas são descartadas."
            item(menu, "Vocabulário pessoal…", editable || editor?.list == .vocabulary ? #selector(editVocabulary) : nil)
            item(menu, "Recusar leituras incertas", editable && !only ? #selector(toggleStrict) : nil,
                 checked: only || prefs.bool(forKey: DictationHints.strictKey))
                .toolTip = "Experimental. Se um trecho for incerto, o ditado inteiro é descartado."
        }
        menu.addItem(.separator())
        let modes = submenu(menu, "Ao terminar o ditado")
        for mode in TextDelivery.allCases {
            item(modes, mode.label, editable ? #selector(selectDelivery(_:)) : nil,
                 checked: mode == TextDelivery.current(prefs), value: mode.rawValue)
        }
        let settings=submenu(menu,"Ajustes")
        if Bundle.main.url(forResource:"Acknowledgements",withExtension:"txt") != nil {
            item(settings,"Agradecimentos",#selector(openAcknowledgements))
        }
        if PracticeUpload().configured && PracticeUpload().hasReceipts && !withdrawing && practice?.session.sending != true {
            item(settings,"Remover clipes compartilhados…",#selector(removePractice))
        }
        if haptics.enabled && !started && !waiting && !arming && waitingForReader == nil && practice?.session.active != true {
            item(settings,"Testar resposta tátil",#selector(testHaptics))
                .toolTip="Apoie um dedo no trackpad para sentir o toque de pronto."
        }
        let cameras=submenu(settings,"Câmera")
        for device in studio.camera.devices {
            item(cameras,device.localizedName,#selector(selectCamera(_:)),checked:device.uniqueID==studio.camera.selectedID,value:device.uniqueID)
        }
        item(settings,"Reiniciar leitor",#selector(restartReader))
        menu.addItem(.separator())
        if !started && !waiting && studio.ready && practice?.session.busy != true {item(menu,"Ler vídeo…",#selector(readVideo))}
        menu.addItem(.separator())
        item(menu,"Encerrar Shiu",#selector(quit)).keyEquivalent="q"
    }
    @objc private func showHint(){hint()}
    @objc private func restartReader(){
        cancel()
        studio.restart()
        practice?.session.updateReader(ready:studio.ready,failed:studio.failed)
        if practice == nil {hud.display("Reiniciando o leitor…",tone:.busy)}
    }
    @objc private func finishHandsFree(){
        guard shortcut.locked,started,holding else{return}
        shortcut.clearSession()
        release()
    }
    @objc private func abortCapture(){cancelByUser()}
    @objc private func allowCamera(){
        if AVCaptureDevice.authorizationStatus(for:.video) == .notDetermined {
            guard !requestedCamera else{return}
            requestedCamera=true
            AVCaptureDevice.requestAccess(for:.video){ _ in DispatchQueue.main.async {
                self.requestedCamera=false
                if self.practice != nil { self.refreshPracticeAccess() }
                else if !self.started && !self.waiting { self.refreshSetup(force:true) }
            } }
        } else { openPrivacyPane(.camera) }
    }
    private func openPrivacyPane(_ step: SetupAccess.Step) {
        guard let destination = step.settingsURL else { return }
        if !NSWorkspace.shared.open(destination) {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security")!)
        }
    }

    @objc private func permission(){
        if paste.trusted {
            if setupAccess.step == .inputMonitoring {
                _ = CGRequestListenEventAccess()
                openPrivacyPane(.inputMonitoring)
            }
            else { retrySetup() }
            return
        }
        if !requestedAccess {
            requestedAccess=true
            paste.requestPermission()
        }
        // The prompt alone can be suppressed after an earlier denial.
        openPrivacyPane(.accessibility)
    }
    @objc private func openAcknowledgements() {
        if let url = Bundle.main.url(forResource:"Acknowledgements",withExtension:"txt") {
            NSWorkspace.shared.open(url)
        }
    }
    @objc private func selectDelivery(_ sender: NSMenuItem) {
        guard canChangePunctuation, !paste.pending, let value = sender.representedObject as? String,
              let mode = TextDelivery(rawValue: value) else { return }
        prefs.set(mode.rawValue, forKey: TextDelivery.key)
    }
    @objc private func editFavorites() { editList(.favorites) }
    @objc private func editVocabulary() { editList(.vocabulary) }
    private func editList(_ list: DictationList) {
        guard canChangePunctuation, !paste.pending else { return }
        if let editor { editor.show(); return }
        let panel = DictationEditor(list, prefs: prefs)
        panel.onClose = { [weak self] in self?.editor = nil }
        editor = panel
        panel.show()
    }
    @objc private func toggleFavorites() {
        guard canChangePunctuation, prefs.stringArray(forKey: DictationList.favorites.key)?.isEmpty == false else {return}
        prefs.set(!prefs.bool(forKey: DictationHints.onlyKey), forKey: DictationHints.onlyKey)
    }
    @objc private func toggleStrict() {
        guard canChangePunctuation else {return}
        prefs.set(!prefs.bool(forKey: DictationHints.strictKey), forKey: DictationHints.strictKey)
    }
    @objc private func toggleSound(){prefs.set(!soundEnabled,forKey:"soundEffects")}
    @objc private func toggleHaptics(){
        haptics.enabled.toggle()
        prefs.set(haptics.enabled,forKey:"trackpadHaptics")
    }
    @objc private func testHaptics(){ haptics.preview() }
    @objc private func retrySetup(){refreshSetup(force:true)}
    @objc private func revealApp(){NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])}
    @objc private func selectCamera(_ sender:NSMenuItem) {
        if let id=sender.representedObject as? String { cancel();studio.camera.select(id);prefs.set(id,forKey:"device") }
    }
    @objc private func readVideo(){
        let panel=NSOpenPanel()
        panel.allowedContentTypes=[.movie,.video]
        panel.allowsMultipleSelection=false
        panel.level = .floating
        panel.begin { [weak self] response in
            guard let self, response == .OK,let url=panel.url,!self.started,!self.waiting else{return}
            self.openVideo(url)
        }
    }
    @objc private func quit(){NSApp.terminate(nil)}
}

extension ShiuApp {
    private var canChangePunctuation: Bool {
        !started && !waiting && !arming && waitingForReader == nil &&
            practice?.session.busy != true && practice?.session.sending != true
    }

    @objc private func toggleContext() {
        guard canChangePunctuation else { return }
        studio.reader.useContext.toggle()
        prefs.set(studio.reader.useContext, forKey: Reader.contextKey)
    }

    @objc private func togglePunctuation() {
        guard canChangePunctuation else { return }
        prefs.automaticPunctuation.toggle()
        studio.reader.usePunctuation = prefs.automaticPunctuation
    }

    @objc private func openPractice() {
        guard !started,!waiting,!arming,waitingForReader == nil else {return}
        if let practice { practice.show(); return }
        paste.cancel()
        shortcut.clearSession()
        hud.hide()
        let session=PracticeSession(deviceID:prefs.string(forKey:"device"),reader:studio.reader)
        session.updateReader(ready:studio.ready,failed:studio.failed)
        session.onPermissions={ [weak self] in self?.checkPracticePermissions() }
        session.inspectAccess={ [weak self] in self?.inspectPracticeAccess() }
        session.refreshAccess()
        let controller=PracticeWindow(session:session)
        practice=controller
        session.onRestart={ [weak self] in self?.restartReader() }
        session.onFinish={ [weak self] in self?.haptics.finish() }
        session.onCue={ [weak self] cue in
            guard let self else {return}
            if let cue {
                if cue == .starting || cue == .warming { self.hud.beginCapture(cue:cue) }
                else { self.hud.signal(cue) }
                if cue.ready {
                    self.haptics.ready()
                    if self.soundEnabled {self.sounds.open()}
                }
            } else {
                self.haptics.reset()
                self.hud.hide()
            }
            self.updateIcon()
        }
        controller.onInterruption={ [weak self] in
            guard let self,self.practicePress else {return}
            self.disarm()
            self.shortcut.clearSession()
        }
        controller.onDismiss={ [weak self] in
            guard let self else{return}
            if self.practicePress {
                self.practicePress=false
                self.shortcut.clearSession()
            }
            if self.practice?.session.needsPermission == false && self.permissionsReady {
                self.prefs.set(true,forKey:"practiceIntroduced")
            }
            self.practice=nil
            if !self.started && !self.waiting {self.refreshSetup(force:true)}
        }
        controller.show()
    }

    private func checkPracticePermissions() {
        guard let session=practice?.session else { return }
        let displayed = session.setupAccess
        // A stale button must never prompt for a different permission.
        guard let access = session.refreshAccess(), access == displayed else { return }
        switch access.step {
        case .accessibility, .inputMonitoring: permission()
        case .reconnect, .ready: break
        case .camera: allowCamera()
        }
    }

    @objc private func removePractice() {
        let client=PracticeUpload()
        guard !withdrawing,client.hasReceipts else {return}
        let confirm=NSAlert()
        confirm.messageText="Remover clipes de prática compartilhados?"
        confirm.informativeText="Isso remove dos servidores do Shiu os conjuntos de prática originais compartilhados deste Mac. Não é possível desfazer um treinamento que já aconteceu."
        confirm.addButton(withTitle:"Cancelar")
        confirm.addButton(withTitle:"Remover clipes")
        NSApp.activate(ignoringOtherApps:true)
        guard confirm.runModal() == .alertSecondButtonReturn else {return}
        withdrawing=true
        Task { @MainActor in
            defer { self.withdrawing=false }
            do {
                try await client.withdrawAll()
                self.hud.display("Clipes compartilhados removidos",tone:.done,seconds:3)
            } catch {
                self.hud.display(error.localizedDescription,tone:.warning,seconds:5)
            }
        }
    }
}
