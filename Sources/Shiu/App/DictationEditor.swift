import AppKit
import SwiftUI

@MainActor
final class DictationEditor: NSObject, NSWindowDelegate, ObservableObject {
    let list: DictationList
    let window: NSWindow
    private let prefs: UserDefaults
    @Published var text: String
    @Published var only: Bool
    @Published var error = ""
    var onClose: (() -> Void)?

    init(_ list: DictationList, prefs: UserDefaults) {
        self.list = list
        self.prefs = prefs
        text = (prefs.stringArray(forKey: list.key) ?? []).joined(separator: "\n")
        only = prefs.bool(forKey: DictationHints.onlyKey)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 530, height: 480),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.title = "Shiu · " + list.title
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: DictationEditorView(editor: self))
        window.center()
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func save() {
        do {
            let lines = try list.parse(text)
            list.save(lines, in: prefs)
            if list == .favorites { prefs.set(only && !lines.isEmpty, forKey: DictationHints.onlyKey) }
            window.close()
        } catch { self.error = error.localizedDescription }
    }

    func windowWillClose(_ notification: Notification) {
        window.contentView = nil
        onClose?()
    }
}

private struct DictationEditorView: View {
    @ObservedObject var editor: DictationEditor
    private var phrases: Bool { editor.list == .favorites }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(editor.list.title).font(.title.bold())
            Text(phrases
                ? "Uma frase curta por linha. Diga uma por vez e faça uma pausa. A grafia e a pontuação serão mantidas."
                : "Um nome ou termo por linha. No ditado livre, o Shiu favorece leituras próximas e preserva a grafia cadastrada.")
                .fixedSize(horizontal: false, vertical: true)
            Text(phrases ? "Exemplo · Pode mudar a reunião para sexta?" : "Exemplos · Shiu, OpenAI ou São Paulo, cada um em sua linha.")
                .foregroundStyle(.secondary)
            TextEditor(text: $editor.text)
                .font(.body).autocorrectionDisabled()
                .padding(8).scrollContentBackground(.hidden)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                .accessibilityLabel(editor.list.title)
            Text("Até 50 linhas de 120 caracteres. Escreva números por extenso.")
                .font(.callout).foregroundStyle(.secondary)
            if phrases {
                Toggle("Usar somente favoritas e recusar frases incertas", isOn: $editor.only)
            }
            if !editor.error.isEmpty { Text(editor.error).foregroundStyle(.red) }
            HStack {
                Button("Limpar") { editor.text = ""; editor.only = false; editor.error = "" }
                Text("Salvo só neste Mac.").foregroundStyle(.secondary).font(.callout)
                Spacer()
                Button("Cancelar") { editor.window.close() }.keyboardShortcut(.cancelAction)
                Button("Salvar") { editor.save() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 530, height: 480)
    }
}
