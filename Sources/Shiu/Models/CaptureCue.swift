import SwiftUI

/// The camera light alone is not evidence that a mouth crop can be decoded.
enum CaptureCue: Equatable {
    case warming, starting, finding, position, recording
    var ready: Bool { self == .recording }
    var title: String {
        switch self {
        case .warming: return "Aguarde · Carregando o leitor"
        case .starting: return "Aguarde · Iniciando a câmera"
        case .finding: return "Aguarde · Procurando seu rosto"
        case .position: return "Olhe para a câmera"
        case .recording: return "Fale agora"
        }
    }
    var color: Color {
        Color(white:ready ? 1 : 0.82)
    }
}
