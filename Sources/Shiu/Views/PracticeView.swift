import SwiftUI

// Use the property wrapper even when the SDK exposes a same-named macro
// whose SwiftUIMacros plug-in is absent from Command Line Tools.
private typealias PracticeState<Value> = SwiftUI.State<Value>

struct PracticeView: View {
    @ObservedObject var session: PracticeSession
    @PracticeState private var selectedAttempt = 0
    @PracticeState private var confirmingDeletion = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    private let secondary = Color(white: 0.73)
    private let muted = Color(white: 0.62)
    private var guided: Bool { session.page == .prompt }
    private var ready: Bool { session.cue == .recording }
    private var starting: Bool { session.active && !ready }
    private var needsRetry: Bool {
        !session.message.isEmpty && !session.needsPermission && !session.active && !session.processing
    }
    private var animation: Animation? { reduce ? nil : .easeOut(duration: 0.19) }

    var body: some View {
        Group {
            switch session.page {
            case .playground, .prompt: exercise
            case .complete, .finished: completion
            case .transfer: transfer
            case .calibrated: calibrated
            case .report: report
            case .profile: profileSettings
            }
        }
        .font(.system(size: 14))
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
        .frame(width: 660, height: 570)
        .background { SetupBackdrop() }
        .animation(animation, value: session.page)
        .preferredColorScheme(.dark)
        .tint(.white)
    }

    private var exercise: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(guided ? session.activity.rawValue : "Teste livre").font(.system(size: 15, weight: .semibold))
                HStack {
                    Spacer()
                    if guided {
                        Button("Cancelar", action: session.skip)
                            .buttonStyle(.plain).foregroundStyle(secondary)
                            .accessibilityHint("Descarta este conjunto de prática e fecha a janela.")
                    } else {
                        Button("Concluído") { session.onClose?() }
                            .buttonStyle(.plain).foregroundStyle(secondary).disabled(session.busy)
                    }
                }.padding(.trailing, 25)
            }
            .frame(height: 40)
            .padding(.top, 30)

            ZStack {
                if guided { progress }
                else if session.supportsPersonalization {
                    HStack(spacing: 8) {
                        Image(systemName: session.calibrated ? "checkmark.circle.fill" : "slider.horizontal.3")
                        Text(session.calibrated ? "Calibração pessoal ativa" : "Sensibilidade padrão")
                        if session.calibrated {
                            Button("Restaurar padrão", action: session.resetCalibration)
                                .buttonStyle(.bordered).disabled(session.busy)
                        }
                        if session.hasContext {
                            Divider().frame(height: 14)
                            Button(session.profile?.enabled == true ? "Perfil pessoal ativo" : "Treino pessoal",
                                   action: session.showProfile)
                                .buttonStyle(.bordered).disabled(session.busy)
                        }
                    }.font(.system(size: 13)).foregroundStyle(secondary)
                }
            }.frame(height: 61)
            PracticeLips(pose: session.pose, active: ready, warming: starting || !session.readerReady)
                .frame(width: 328, height: 130)

            VStack(spacing: 0) {
                Text(headline)
                    .font(.system(size: headline.count <= 21 ? 42 : 33, weight: .semibold))
                    .tracking(headline.count <= 21 ? -1.5 : -0.98)
                    .lineLimit(guided ? 2 : 3)
                    .truncationMode(.head)
                    .minimumScaleFactor(0.68)
                    .frame(width: 548, height: 96)
                    .id(guided ? session.index : -1)
                    .transition(.opacity)
                    .animation(animation, value: session.index)
                Text(detail)
                    .font(.system(size: 15))
                    .foregroundStyle(needsRetry ? .white : secondary)
                    .lineSpacing(3).lineLimit(2).minimumScaleFactor(0.87)
                    .frame(width: 530, height: 48, alignment: .top)
                status.frame(height: 56).padding(.top, 6)
            }
            Spacer()
            VStack(spacing: 10) {
                if !guided {
                    HStack(spacing: 22) {
                        if session.supportsPersonalization {
                            Button(session.calibrated ? "Recalibrar" : "Calibrar meus lábios") {
                                session.start(.calibration)
                            }
                            Button("Medir precisão") { session.start(.assessment) }
                        }
                        Button("Praticar seis frases") { session.start() }
                    }
                    .font(.system(size: 14, weight: .medium))
                    .buttonStyle(.bordered).disabled(session.busy)
                }
                Text(session.practiceNotice)
                    .foregroundStyle(secondary)
                    .font(.system(size: 12)).lineSpacing(3).frame(width: 560)
            }.padding(.bottom, 24)
        }
    }

    private var progress: some View {
        HStack(spacing: 11) {
            HStack(spacing: 4) {
                ForEach(session.phrases.indices, id: \.self) { i in
                    Capsule().fill(.white.opacity(i < session.index ? 0.93 : i == session.index ? 0.52 : 0.15))
                        .frame(width: 20, height: 3)
                }
            }
            Text("\(session.index + 1) de \(session.phrases.count)")
                .font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Frase \(session.index + 1) de \(session.phrases.count)")
        .animation(animation, value: session.index)
    }

    private var headline: String {
        if guided { return session.phrase.text }
        if session.transcript.isEmpty { return "Diga qualquer coisa." }
        let text = session.transcript
        if text.count <= 108 { return text }
        return "…" + text.suffix(106)
    }

    private var detail: String {
        if session.readerFailed { return "O leitor local parou." }
        if !session.message.isEmpty && !session.processing { return session.message }
        if session.processing { return guided ? "Verificando a frase…" : "Finalizando suas palavras…" }
        if starting { return "Aguarde o sinal vermelho." }
        if guided && session.activity != .practice {
            return ready ? "Diga a frase inteira e solte a tecla Option direita." : "Segure a tecla, aguarde o sinal vermelho e diga a frase."
        }
        if ready { return guided ? "Diga a frase e faça uma pausa." : "Solte a tecla Option direita quando terminar." }
        if session.matched { return "Acertou! Aqui vem a próxima." }
        if guided { return "Aguarde o sinal vermelho e diga esta frase bem baixinho." }
        if !session.transcript.isEmpty { return "Tente outra frase ou pratique com as frases sugeridas." }
        return "Aguarde o sinal vermelho e fale bem baixinho, naturalmente."
    }

    @ViewBuilder private var status: some View {
        if session.needsPermission {
            Button("Permitir acesso") { session.onPermissions?() }.buttonStyle(PracticeButton())
        } else if session.readerFailed {
            Button("Reiniciar leitor") { session.onRestart?() }.buttonStyle(PracticeButton())
        } else if session.processing || !session.readerReady || starting {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(session.processing ? (session.needsRelease ? "Solte a tecla Option direita" : "Lendo…")
                     : session.cue?.title ?? "Preparando…")
            }.fontWeight(.medium)
        } else if ready {
            HStack(spacing: 9) {
                Circle().fill(Color(red: 1, green: 0.26, blue: 0.24)).frame(width: 8, height: 8)
                Text("Fale agora").font(.system(size: 16, weight: .semibold))
            }
        } else if session.needsRelease {
            Text("Solte a tecla Option direita").fontWeight(.medium)
        } else {
            HStack(spacing: 8) {
                Text("Segure")
                Text("Option direita ⌥")
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 11).padding(.vertical, 6)
                    .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.24)))
                    .shadow(color: .black.opacity(0.28), radius: 2, y: 2)
                if session.recordsClip { Text("para gravar e compartilhar") }
                else if needsRetry { Text("para tentar de novo") }
            }.font(.system(size: 16, weight: .medium))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(session.recordsClip ? "Segure a tecla Option direita para gravar e compartilhar" :
                                    needsRetry ? "Segure a tecla Option direita para tentar de novo" : "Segure a tecla Option direita")
        }
    }

    private var profileSettings: some View {
        VStack(spacing: 18) {
            Image(systemName: "person.crop.circle").font(.system(size: 42, weight: .light))
            Text("Treino pessoal").font(.system(size: 28, weight: .semibold))
            Text("Diga seis frases para ajustar a leitura aos seus movimentos. O treino é experimental e pode aumentar os erros.")
                .frame(width: 460).lineSpacing(3)
            VStack(alignment: .leading, spacing: 12) {
                Label("A câmera só é usada enquanto você segura a Option direita.", systemImage: "camera")
                Label("Só o perfil numérico fica neste Mac. Nenhum vídeo é salvo ou enviado.", systemImage: "lock")
                Label("Ao concluir, o novo perfil substitui o anterior. Você pode desativá-lo ou apagá-lo.", systemImage: "arrow.counterclockwise")
            }.font(.system(size: 13)).multilineTextAlignment(.leading).frame(width: 440)
                .padding(18).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
            if let profile = session.profile {
                HStack(spacing: 16) {
                    Text(profile.enabled ? "Perfil ativo" : "Perfil desativado").foregroundStyle(secondary)
                    Button(profile.enabled ? "Desativar" : "Ativar", action: session.toggleProfile)
                    Button("Apagar perfil") { confirmingDeletion = true }
                        .alert("Apagar o perfil pessoal?", isPresented: $confirmingDeletion) {
                            Button("Cancelar", role: .cancel) {}
                            Button("Apagar", role: .destructive, action: session.deleteProfile)
                        } message: { Text("Para recuperá-lo, você precisará fazer o treino de novo.") }
                }.buttonStyle(.bordered)
            }
            Text(session.message).font(.system(size: 13)).foregroundStyle(secondary).frame(height: 18)
            HStack(spacing: 18) {
                Button("Voltar", action: session.returnToPlayground).buttonStyle(.plain)
                Button("Medir precisão") {
                    selectedAttempt = 0
                    session.returnToPlayground()
                    session.start(.assessment)
                }.buttonStyle(.bordered)
                Button(session.profile == nil ? "Treinar e ativar" : "Treinar e substituir") {
                    session.start(.training)
                }.buttonStyle(PracticeButton())
            }
        }
    }

    private var calibrated: some View {
        VStack(spacing: 20) {
            Image(systemName: "checkmark.circle").font(.system(size: 48))
            Text("Sensibilidade ajustada").font(.system(size: 32, weight: .semibold))
            Text("O leitor usará os movimentos das seis frases para detectar quando você começa e termina de falar.")
                .frame(width: 425).foregroundStyle(secondary)
            Text("Meça o resultado com outras seis frases.")
                .foregroundStyle(secondary)
            Button("Medir precisão agora") {
                session.returnToPlayground()
                session.start(.assessment)
            }.buttonStyle(PracticeButton())
            Button("Voltar ao teste livre") { selectedAttempt = 0; session.returnToPlayground() }.buttonStyle(.plain)
        }
    }

    private func metric(_ name: String, _ score: ReadingTest.Score, previous: ReadingTest.Score?) -> some View {
        VStack(spacing: 5) {
            Text(name).foregroundStyle(secondary)
            Text(score.wer).font(.system(size: 32, weight: .semibold)).monospacedDigit()
            Text("\(score.edits) erros em \(score.words) palavras · \(score.exact)/6 frases exatas")
                .font(.system(size: 12))
            if let previous {
                let mode = session.previousScore?.personalized.map { $0 ? "com perfil" : "sem perfil" }
                Text(["Anterior", mode, previous.wer].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(secondary)
            }
        }.frame(width: 273)
    }

    private func comparison(_ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundStyle(secondary).frame(width: 76, alignment: .leading)
            Text(text).lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.leading).help(text)
        }
    }

    private var report: some View {
        let scores = session.test.summary
        return VStack(spacing: 15) {
            Text("Taxa de erro por palavra").font(.system(size: 26, weight: .semibold))
            Text("Quanto menor, melhor. Acentos contam. Maiúsculas e pontuação são ignoradas.")
                .font(.system(size: 13)).foregroundStyle(secondary)
            HStack(spacing: 10) {
                metric("Leitura original", scores.raw, previous: session.previousScore?.raw)
                if session.hasContext {
                    Divider()
                    metric("Com correção contextual", scores.corrected, previous: session.previousScore?.corrected)
                }
            }.frame(height: 103)
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    ForEach(session.test.attempts.indices, id: \.self) { i in
                        let attempt = session.test.attempts[i]
                        let exact = ReadingTest.tokens(attempt.prompt) == ReadingTest.tokens(attempt.raw)
                        Button { selectedAttempt = i } label: {
                            Label("\(i + 1)", systemImage: exact ? "checkmark" : "xmark")
                                .font(.system(size: 13, weight: .medium))
                                .frame(width: 65, height: 30)
                                .foregroundStyle(selectedAttempt == i ? Color.black : Color.white)
                                .background(.white.opacity(selectedAttempt == i ? 1 : 0.1), in: Capsule())
                        }.buttonStyle(.plain)
                         .accessibilityLabel("Frase \(i + 1), \(exact ? "correta" : "com erros") na leitura original")
                    }
                }
                if session.test.attempts.indices.contains(selectedAttempt) {
                    let attempt = session.test.attempts[selectedAttempt]
                    VStack(alignment: .leading, spacing: 10) {
                        comparison("Frase", attempt.prompt)
                        comparison("Leitura", attempt.raw.isEmpty ? "Nenhuma palavra reconhecida" : attempt.raw)
                        if session.hasContext {
                            comparison("Correção", attempt.correctionDetail)
                        }
                    }
                    .padding(18).frame(width: 540, alignment: .leading)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
                }
            }.frame(height: 228)
            let mode = session.hasContext ? (session.profile?.enabled == true ? "Com perfil · " : "Sem perfil · ") : ""
            Text(mode + "As frases são descartadas ao sair do resultado.")
                .font(.caption).foregroundStyle(secondary)
            HStack(spacing: 22) {
                Button("Voltar ao teste livre") { selectedAttempt = 0; session.returnToPlayground() }.buttonStyle(.plain)
                if session.hasContext {
                    Button("Treino pessoal") {
                        selectedAttempt = 0
                        session.returnToPlayground()
                        session.showProfile()
                    }.buttonStyle(.bordered)
                }
                Button("Concluído") { session.onClose?() }.buttonStyle(PracticeButton())
            }
        }.padding(.vertical, 30)
    }

    private var transfer: some View {
        VStack(spacing: 18) {
            PracticeLips(pose: .rest, active: false, warming: session.sending)
                .frame(width: 272, height: 108)
            if session.sending {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Compartilhando seis clipes…").fontWeight(.medium)
                }
            } else {
                Text("O compartilhamento não foi concluído.").font(.system(size: 28, weight: .semibold))
                Text(session.message).foregroundStyle(secondary).lineSpacing(3).frame(width: 450)
                Button("Tentar de novo", action: session.retryUpload).buttonStyle(PracticeButton())
                Button("Cancelar", action: session.skip).buttonStyle(.plain).foregroundStyle(secondary)
            }
        }
    }

    private var completion: some View {
        VStack(spacing: 0) {
            Spacer()
            PracticeLips(pose: .rest, active: false, warming: false).frame(width: 272, height: 108)
            Text("Tudo pronto.")
                .font(.system(size: 37, weight: .semibold)).tracking(-1.2).padding(.top, 18)
            Text(session.page == .finished ? "O Shiu recebeu os seis clipes. Obrigado por ajudar a treiná-lo." : "As seis frases conferiram neste Mac. Nenhum clipe foi enviado.")
                .font(.system(size: 16)).foregroundStyle(secondary).padding(.top, 10)
            Button(session.needsRelease ? "Solte a tecla Option direita" : "Concluído") { session.onClose?() }
                .buttonStyle(PracticeButton()).keyboardShortcut(.defaultAction)
                .padding(.top, 32).disabled(session.needsRelease)
            Spacer()
            Text("Segure a tecla Option direita para ditar. Toque duas vezes para mãos livres. Esc cancela.")
                .font(.system(size: 12)).foregroundStyle(muted).padding(.bottom, 24)
        }
    }
}

private struct PracticeButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 14, weight: .semibold))
            .padding(.horizontal, 18).frame(minWidth: 176, minHeight: 42)
            .foregroundStyle(.black)
            .background(Color.white, in: Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.35)
            .contentShape(Capsule())
    }
}
