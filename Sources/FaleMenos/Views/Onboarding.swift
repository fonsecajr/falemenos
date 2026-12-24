import AppKit
import AVFoundation
import SwiftUI

/// Permissions and Playground share the window while the local reader warms up.
struct Onboarding: View {
    @ObservedObject var session: PracticeSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            SetupBackdrop()
            if session.needsPermission {
                SetupAccessView(access: session.setupAccess, showRecovery: session.showAccessRecovery,
                                recheck: { session.refreshAccess(recheck: true) },
                                enable: { session.onPermissions?() })
                if !session.readerReady && !session.readerFailed {
                    HStack(spacing: 7) {
                        ProgressView().controlSize(.small)
                        Text("Preparando…").font(.system(size: 12))
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(.top, 35).padding(.trailing, 25)
                }
            } else {
                PracticeView(session: session)
            }
        }
        .frame(width: 660, height: 570)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .tint(.white)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.20), value: session.needsPermission)
    }
}

struct SetupBackdrop: View {
    var body: some View {
        RadialGradient(colors: [Color(white: 0.153), Color(white: 0.090), Color(white: 0.052)],
                       center: UnitPoint(x: 0.5, y: 0.34), startRadius: 0, endRadius: 408)
    }
}

struct SetupAction: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 14, weight: .semibold))
            .padding(.horizontal, 22).frame(minWidth: 170, minHeight: 42)
            .foregroundStyle(.black)
            .background(.white, in: Capsule())
            .contentShape(Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.40)
    }
}

private struct Wordmark: View {
    var body: some View {
        HStack(spacing: 7) {
            Image(nsImage: FaleMenosMark.image(active: false)).accessibilityHidden(true)
            Text("FaleMenos").font(.system(size: 16, weight: .semibold)).tracking(-0.3)
        }
        .frame(height: 26).padding(.top, 30)
    }
}

struct SetupAccess: Equatable {
    enum Step { case accessibility, inputMonitoring, reconnect, camera, ready }

    let needsAccessibility: Bool
    let camera: AVAuthorizationStatus
    var needsInputMonitoring = false
    var needsShortcutRetry = false

    var step: Step {
        if needsAccessibility { return .accessibility }
        if needsInputMonitoring { return .inputMonitoring }
        if needsShortcutRetry { return .reconnect }
        return camera == .authorized ? .ready : .camera
    }

    static let privacySection = "Privacidade e Segurança"
    static var controlPane: String {
        if #available(macOS 27, *) { return "Controle do Dispositivo e Acesso a Dados" }
        return "Acessibilidade"
    }

    var pane: String? {
        switch step {
        case .accessibility: return Self.controlPane
        case .inputMonitoring: return "Monitoração de Entrada"
        default: return nil
        }
    }

    var opensSettings: Bool {
        pane != nil || (step == .camera && camera == .denied)
    }

    var action: String {
        if step == .accessibility { return "Abrir \(Self.privacySection)" }
        if let pane { return "Abrir Ajustes de \(pane)" }
        if step == .reconnect { return "Verificar a tecla Option direita" }
        if step == .ready { return "Continuar" }
        return camera == .notDetermined ? "Permitir acesso à câmera" : "Abrir ajustes da câmera"
    }

    var instruction: String {
        switch step {
        case .accessibility: return "Ative o botão ao lado do FaleMenos para que ele detecte a tecla Option direita e cole o texto onde você digita."
        case .inputMonitoring: return "Isso permite que o FaleMenos detecte a tecla Option direita enquanto você usa outros apps."
        case .reconnect: return "O acesso está ativado. Verifique o atalho para continuar."
        case .ready: return "Todas as permissões estão ativadas."
        case .camera:
            switch camera {
            case .notDetermined: return "Clique em Permitir quando o macOS pedir acesso à câmera."
            case .restricted: return "O acesso à câmera está restrito neste Mac. Verifique com seu administrador."
            default: return "Em Privacidade e Segurança → Câmera, ative o FaleMenos."
            }
        }
    }
}

extension SetupAccess.Step {
    var settingsURL: URL? {
        let pane: String
        switch self {
        case .accessibility: pane = "Privacy_Accessibility"
        case .inputMonitoring: pane = "Privacy_ListenEvent"
        case .camera: pane = "Privacy_Camera"
        case .reconnect, .ready: return nil
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane)
    }
}

struct SetupAccessView: View {
    let access: SetupAccess
    let showRecovery: Bool
    let recheck: () -> Void
    let enable: () -> Void
    private let app = Bundle.main.bundleURL
    private var name: String { app.pathExtension == "app" ? app.lastPathComponent : "FaleMenos.app" }

    var body: some View {
        VStack(spacing: 0) {
            Wordmark()
            Spacer()
            if let pane = access.pane {
                guidance(for: pane)
            } else {
                remainingAccess
            }
        }
    }

    private func guidance(for pane: String) -> some View {
        Group {
            Text(access.step == .accessibility ? "Permita o acesso do FaleMenos" : "Ative \(pane).")
                .font(.system(size: 33, weight: .semibold)).tracking(-1)
                .accessibilityAddTraits(.isHeader)
            Text(access.instruction)
                .font(.system(size: 15)).foregroundStyle(Color(white: 0.76))
                .multilineTextAlignment(.center).frame(width: 535).padding(.top, 10)
            // This is an illustration of the next action in System Settings.
            // Clicking anywhere on it opens the same pane as the primary button.
            Button(action: enable) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 9) {
                        Image(systemName: "gearshape.fill").font(.system(size: 15))
                        Text(SetupAccess.privacySection)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                        Text(pane).foregroundStyle(.white)
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color(white: 0.75)).lineLimit(1).minimumScaleFactor(0.8).frame(height: 46)
                    Divider()
                    HStack(spacing: 11) {
                        Image(nsImage: NSApp.applicationIconImage)
                            .resizable().scaledToFit().frame(width: 35, height: 35)
                        Text(name).lineLimit(1).truncationMode(.middle)
                            .font(.system(size: 15, weight: .medium))
                        Spacer()
                        Text("Ativar").font(.system(size: 13, weight: .medium))
                        Image(systemName: "arrow.right").font(.system(size: 13, weight: .semibold))
                        Capsule().fill(.white)
                            .frame(width: 38, height: 22)
                            .overlay(alignment: .trailing) {
                                Circle().fill(Color(white: 0.15)).frame(width: 18, height: 18)
                                    .padding(.trailing, 2)
                            }
                    }.frame(height: 68)
                }
                .padding(.horizontal, 20).frame(width: 540)
                .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.11)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Abrir \(SetupAccess.privacySection), \(pane). Ative o botão ao lado de \(name).")
            .padding(.top, 24)
            settingsActions.padding(.top, 26)
            Spacer()
            Group {
                if access.step == .accessibility {
                    if showRecovery {
                        Text("Se o acesso travou, remova o FaleMenos da lista com **−**. Clique no botão abaixo e arraste o app do Finder para a lista. Ative o FaleMenos e clique em **Avançar**.")
                    } else {
                        Text("Se o acesso travar, remova o FaleMenos da lista com **−**. Para adicioná-lo, clique no botão abaixo e arraste o app do Finder para a lista nos Ajustes.")
                    }
                } else if showRecovery {
                    Text("Se o botão já estiver ligado, remova o FaleMenos da lista com **−** e adicione o app do Finder com **+**. Ative-o e clique em **Avançar**. Não é preciso desinstalar.")
                } else {
                    Text("Use **+** para adicionar o FaleMenos. Se o acesso travar, remova o app da lista com **−** e adicione-o novamente com **+**.")
                }
            }
            .multilineTextAlignment(.center).frame(width: 520)
            .font(.system(size: 13)).foregroundStyle(Color(white: 0.76))
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([app])
            } label: {
                HStack(spacing: 5) {
                    Text("Mostrar \(name) no Finder").lineLimit(1).truncationMode(.middle)
                    Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold))
                }.font(.system(size: 13, weight: .medium))
            }
            .buttonStyle(.plain).help(app.path)
            .padding(.top, 8).padding(.bottom, 35)
        }
    }

    private var settingsActions: some View {
        HStack(spacing: 20) {
            Button(access.action, action: enable)
                .buttonStyle(.plain).font(.system(size: 14, weight: .medium))
                .padding(.horizontal, 8)
            Button("Avançar", action: recheck)
                .buttonStyle(SetupAction()).keyboardShortcut(.defaultAction)
        }
    }

    private var remainingAccess: some View {
        Group {
            Text(access.step == .camera ? "Acesso à câmera." : "Option direita.")
                .font(.system(size: 36, weight: .semibold)).tracking(-1)
                .accessibilityAddTraits(.isHeader)
            Text("Seu Mac lê seus lábios localmente. O microfone continua desligado.")
                .font(.system(size: 15)).foregroundStyle(Color(white: 0.76))
                .padding(.top, 9).padding(.bottom, 31)
            VStack(spacing: 0) {
                Divider()
                accessRow(SetupAccess.controlPane, symbol: "option", granted: !access.needsAccessibility,
                          detail: "Detecta a tecla Option direita e cola no campo de texto em uso.")
                Divider()
                accessRow("Câmera", symbol: "camera", granted: access.camera == .authorized,
                          detail: "Inicia quando você pressiona Option direita para ditar.")
                Divider()
            }.frame(width: 530)
            Spacer()
            Text(showRecovery && access.opensSettings
                 ? "O acesso à câmera continua desativado. Ative o FaleMenos nos ajustes de Câmera e clique em Avançar."
                 : access.instruction).font(.system(size: 14))
                .foregroundStyle(Color(white: 0.79)).multilineTextAlignment(.center)
                .lineSpacing(2).frame(width: 450, height: 44)
            Group {
                if access.opensSettings {
                    settingsActions
                } else {
                    Button(access.action, action: enable)
                        .buttonStyle(SetupAction()).keyboardShortcut(.defaultAction)
                }
            }.padding(.top, 15).padding(.bottom, 42)
        }
    }

    private func accessRow(_ name: String, symbol: String, granted: Bool, detail: String) -> some View {
        HStack(spacing: 17) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .medium))
                .frame(width: 40, height: 38)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.13)))
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.system(size: 16, weight: .medium))
                Text(detail).font(.system(size: 14)).foregroundStyle(Color(white: 0.72))
            }
            Spacer()
            Image(systemName: granted ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 19)).foregroundStyle(.white.opacity(granted ? 0.95 : 0.34))
        }
        .frame(height: 84)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(granted ? "permitido" : "não ativado"). \(detail)")
    }
}
