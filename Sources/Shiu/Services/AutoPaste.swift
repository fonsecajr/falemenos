import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum TextDelivery: String, CaseIterable {
    case direct, paste, copy
    static let key = "dictation.delivery"
    var label: String {
        switch self {
        case .direct: return "Digitar direto, sem copiar"
        case .paste: return "Copiar e colar"
        case .copy: return "Apenas copiar"
        }
    }
    static func current(_ prefs: UserDefaults) -> Self {
        if let stored = prefs.string(forKey: key), let mode = Self(rawValue: stored) { return mode }
        guard prefs.object(forKey: "pasteOnRelease") as? Bool != false else { return .copy }
        return Reader.bundledLanguage == "pt" ? .direct : .paste
    }
}

/// Main-loop, one-shot insertion. Only a transient field reference and range are held, never field text.
final class AutoPaste {
    private struct Target {
        let pid: pid_t
        let field: AXUIElement
        let selection: NSRange?
    }

    private let board: NSPasteboard
    init(board: NSPasteboard = .general) { self.board = board }

    private var target: Target?
    private var delayed: DispatchWorkItem?
    var pending:Bool { delayed != nil }
    private var generation = 0
    var trusted: Bool { AXIsProcessTrusted() }

    func requestPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    func captureTarget() {
        cancel()
        target = focusedTarget()
    }

    func cancel() {
        generation &+= 1
        delayed?.cancel()
        delayed = nil
        target = nil
    }

    private func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private func focusedTarget() -> Target? {
        guard trusted, !IsSecureEventInputEnabled(),
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              pid != ProcessInfo.processInfo.processIdentifier else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        guard let raw = attribute(kAXFocusedUIElementAttribute, of: app),
              CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        let field = raw as! AXUIElement
        AXUIElementSetMessagingTimeout(field, 0.12)
        guard attribute(kAXSubroleAttribute, of: field) as? String != kAXSecureTextFieldSubrole else {
            return nil
        }
        var selection: NSRange?
        if let value = attribute(kAXSelectedTextRangeAttribute, of: field),
           CFGetTypeID(value) == AXValueGetTypeID() {
            var range = CFRange()
            if AXValueGetValue(value as! AXValue, .cfRange, &range), range.location >= 0, range.length >= 0 {
                selection = NSRange(location: range.location, length: range.length)
            }
        }
        // Do not send Paste to e.g. a Finder list or the default button of a dialog.
        if selection == nil {
            let roles = [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole]
            guard let role = attribute(kAXRoleAttribute, of: field) as? String,
                  roles.contains(role) else { return nil }
        }
        return Target(pid: pid, field: field, selection: selection)
    }

    /// Direct delivery never reads or writes the pasteboard and never synthesizes keys.
    /// An AX timeout can mean the write succeeded, so do not retry the write.
    func insertDirectly(_ text: String, completion: @escaping (String) -> Void) {
        guard !text.isEmpty, let destination = target, destination.selection != nil else {
            cancel()
            completion("Sem campo editável · nada digitado")
            return
        }
        waitForRelease(text, retries: 50, completion: completion)
    }

    private func waitForRelease(_ text: String, retries: Int, completion: @escaping (String) -> Void) {
        delayed = nil
        guard let destination = target else { return }
        if modifiersHeld && retries > 0 {
            let token = generation
            let item = DispatchWorkItem { [weak self] in
                guard let self, token == self.generation else { return }
                self.waitForRelease(text, retries: retries - 1, completion: completion)
            }
            delayed = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.025, execute: item)
            return
        }
        target = nil
        guard !modifiersHeld, let current = focusedTarget(),
              current.pid == destination.pid, CFEqual(current.field, destination.field),
              current.selection == destination.selection else {
            completion("O campo ou a seleção mudou · nada digitado")
            return
        }
        var writable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(current.field, kAXSelectedTextAttribute as CFString,
                                              &writable) == .success, writable.boolValue else {
            completion("Campo incompatível · tente o modo Copiar e colar")
            return
        }
        guard trusted, !modifiersHeld, !IsSecureEventInputEnabled(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == current.pid else {
            completion("Acesso interrompido · nada digitado")
            return
        }
        let result = AXUIElementSetAttributeValue(current.field, kAXSelectedTextAttribute as CFString,
                                                  text as CFString)
        completion(result == .success ? "Digitado" : "Confira o campo · inserção não confirmada")
    }

    func deliver(_ text: String, paste: Bool, completion: @escaping (String) -> Void) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.deliver(text, paste: paste, completion: completion) }
            return
        }
        let destination = target
        cancel()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            completion("Sem texto")
            return
        }
        commit(text, paste:paste && destination != nil, destination:destination, change:board.changeCount,
               retries:50, completion:completion, requested:paste)
    }

    // Wait before touching the clipboard. Escape can abort the entire operation
    // while macOS still reports a pressed modifier after the release event.
    private func commit(_ text:String, paste:Bool, destination:Target?, change:Int, retries:Int,
                        completion:@escaping(String)->Void, requested:Bool) {
        delayed=nil
        guard change == board.changeCount else { completion("Área de transferência alterada");return }
        if paste && retries>0 && modifiersHeld {
            let token=generation
            let item=DispatchWorkItem { [weak self] in
                guard let self,self.generation==token else{return}
                self.commit(text,paste:paste,destination:destination,change:change,retries:retries-1,
                            completion:completion,requested:requested)
            }
            delayed=item
            DispatchQueue.main.asyncAfter(deadline:.now()+0.025,execute:item)
            return
        }
        board.clearContents()
        guard board.setString(text, forType: .string) else {
            completion("Falha ao copiar")
            return
        }
        guard requested else { completion("Copiado"); return }
        guard let destination else { completion("Copiado · pressione ⌘V"); return }
        target = destination
        attempt(change: board.changeCount, completion: completion)
    }

    private var modifiersHeld: Bool {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        return !flags.intersection([.maskControl, .maskCommand, .maskAlternate, .maskShift]).isEmpty
    }

    private func attempt(change: Int, completion: @escaping (String) -> Void) {
        delayed = nil
        guard let destination = target else { return }
        func finish(_ message: String) {
            target = nil
            completion(message)
        }
        guard board.changeCount == change else { return finish("Área de transferência alterada") }
        guard trusted, !IsSecureEventInputEnabled(), !modifiersHeld else { return finish("Copiado · pressione ⌘V") }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == destination.pid else {
            return finish("Copiado · foco mudou")
        }
        guard let current = focusedTarget(), current.pid == destination.pid,
              CFEqual(destination.field, current.field), current.selection == destination.selection else {
            return finish("Copiado · foco mudou")
        }
        guard let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false),
              !modifiersHeld, !IsSecureEventInputEnabled(), trusted,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == destination.pid else {
            return finish("Copiado · pressione ⌘V")
        }
        guard board.changeCount == change else { return finish("Área de transferência alterada") }
        for event in [down, up] {
            event.flags = .maskCommand
            event.postToPid(destination.pid)
        }
        finish("Copiado")
    }
}
