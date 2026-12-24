struct PracticePhrase: Codable, Identifiable, Equatable {
    let id: String
    let text: String
    let focus: String
}

/// Preserve IDs and wording once recordings exist. A new script gets a new version.
enum PracticeCorpus {
    static let version = "en-GB-v1"

    private static let anchors: [PracticePhrase] = [
        .init(id: "a01", text: "Good morning, everyone.", focus: "anchor"),
        .init(id: "a02", text: "Could you move the meeting to Friday?", focus: "anchor")
    ]

    private static let closures: [PracticePhrase] = [
        .init(id: "p01", text: "Please put the map in the post.", focus: "closures"),
        .init(id: "p02", text: "Maybe we could book a bigger room.", focus: "closures"),
        .init(id: "p03", text: "The button at the bottom is missing.", focus: "closures"),
        .init(id: "p04", text: "Pop a reminder in my calendar.", focus: "closures"),
        .init(id: "p05", text: "Make a backup before you begin.", focus: "closures"),
        .init(id: "p06", text: "Both pictures came out a bit blurry.", focus: "closures"),
        .init(id: "p07", text: "The budget looks much better now.", focus: "closures"),
        .init(id: "p08", text: "Copy the message into a blank page.", focus: "closures"),
        .init(id: "p09", text: "We might be a few minutes late.", focus: "closures"),
        .init(id: "p10", text: "Let me know when the parcel arrives.", focus: "closures"),
        .init(id: "p11", text: "I can pick up some milk on the way.", focus: "closures"),
        .init(id: "p12", text: "The printer has run out of paper.", focus: "closures"),
        .init(id: "p13", text: "Can we swap the top and bottom rows?", focus: "closures"),
        .init(id: "p14", text: "Put me down for the morning shift.", focus: "closures"),
        .init(id: "p15", text: "I'll be back in a moment.", focus: "closures"),
        .init(id: "p16", text: "Send me a copy of the final plan.", focus: "closures")
    ]

    private static let transitions: [PracticePhrase] = [
        .init(id: "v01", text: "Have you seen the new office?", focus: "transitions"),
        .init(id: "v02", text: "Save the first draft in this folder.", focus: "transitions"),
        .init(id: "v03", text: "The weather was lovely on the coast.", focus: "transitions"),
        .init(id: "v04", text: "Let's review the figures over lunch.", focus: "transitions"),
        .init(id: "v05", text: "Which view do you prefer?", focus: "transitions"),
        .init(id: "v06", text: "We've got enough food for the weekend.", focus: "transitions"),
        .init(id: "v07", text: "The video freezes halfway through.", focus: "transitions"),
        .init(id: "v08", text: "Turn the volume down a little.", focus: "transitions"),
        .init(id: "v09", text: "I found a few things we can improve.", focus: "transitions"),
        .init(id: "v10", text: "Who's looking after the volunteers?", focus: "transitions"),
        .init(id: "v11", text: "Leave the envelope by the front door.", focus: "transitions"),
        .init(id: "v12", text: "The coffee shop is just over the road.", focus: "transitions"),
        .init(id: "v13", text: "You'll find the full list below.", focus: "transitions"),
        .init(id: "v14", text: "Give the soup a few more minutes.", focus: "transitions"),
        .init(id: "v15", text: "Thanks for sorting out the travel.", focus: "transitions"),
        .init(id: "v16", text: "The flight was smoother than I expected.", focus: "transitions")
    ]

    private static let numbers: [PracticePhrase] = [
        .init(id: "n01", text: "Can we start at half past nine?", focus: "numbers"),
        .init(id: "n02", text: "I need two tickets for the show.", focus: "numbers"),
        .init(id: "n03", text: "The first train leaves at six fifteen.", focus: "numbers"),
        .init(id: "n04", text: "Let's meet at quarter to eight.", focus: "numbers"),
        .init(id: "n05", text: "Change the date to the third of May.", focus: "numbers"),
        .init(id: "n06", text: "There are twelve people on the call.", focus: "numbers"),
        .init(id: "n07", text: "It costs twenty pounds a month.", focus: "numbers"),
        .init(id: "n08", text: "We have three weeks left.", focus: "numbers"),
        .init(id: "n09", text: "The total came to thirteen pounds.", focus: "numbers"),
        .init(id: "n10", text: "The total came to thirty pounds.", focus: "numbers"),
        .init(id: "n11", text: "Meet me on platform four.", focus: "numbers"),
        .init(id: "n12", text: "Room seven is on the ground floor.", focus: "numbers"),
        .init(id: "n13", text: "The final score was two nil.", focus: "numbers"),
        .init(id: "n14", text: "Leave a gap of ten minutes.", focus: "numbers"),
        .init(id: "n15", text: "Set a timer for fifteen minutes.", focus: "numbers"),
        .init(id: "n16", text: "Set a timer for fifty minutes.", focus: "numbers")
    ]

    private static let contrasts: [PracticePhrase] = [
        .init(id: "c01", text: "I can make it on Monday.", focus: "contrast"),
        .init(id: "c02", text: "I can't make it on Monday.", focus: "contrast"),
        .init(id: "c03", text: "Please include the last paragraph.", focus: "contrast"),
        .init(id: "c04", text: "Please remove the last paragraph.", focus: "contrast"),
        .init(id: "c05", text: "We should send the update today.", focus: "contrast"),
        .init(id: "c06", text: "We shouldn't send the update today.", focus: "contrast"),
        .init(id: "c07", text: "Show me the notes from last week.", focus: "contrast"),
        .init(id: "c08", text: "Show me the votes from last week.", focus: "contrast"),
        .init(id: "c09", text: "That's the file I was looking for.", focus: "contrast"),
        .init(id: "c10", text: "That's not the file I was looking for.", focus: "contrast"),
        .init(id: "c11", text: "Is the front door locked?", focus: "contrast"),
        .init(id: "c12", text: "Is the front door unlocked?", focus: "contrast"),
        .init(id: "c13", text: "Keep the light on for now.", focus: "contrast"),
        .init(id: "c14", text: "Keep the light off for now.", focus: "contrast"),
        .init(id: "c15", text: "I'll check the train times.", focus: "contrast"),
        .init(id: "c16", text: "I'll check the flight times.", focus: "contrast")
    ]

    static let all = anchors + closures + transitions + numbers + contrasts

    /// Cover all four speaking skills in every set. The two former anchors
    /// can still appear as extra prompts, but no sentence or slot is fixed.
    static func session(excluding previous: Set<String> = []) -> [PracticePhrase] {
        practiceSet(from: [closures, transitions, numbers, contrasts], extras: all, excluding: previous)
    }
}

/// One prompt per skill pool, then former anchors up to six, all shuffled.
private func practiceSet(from pools: [[PracticePhrase]], extras: [PracticePhrase],
                         excluding previous: Set<String>) -> [PracticePhrase] {
    var choices = pools.compactMap { pool in
        pool.filter { !previous.contains($0.id) }.randomElement()
    }
    let used = previous.union(choices.map(\.id))
    let spare = extras.filter { !used.contains($0.id) }.shuffled()
    choices.append(contentsOf: spare.prefix(6 - choices.count))
    return choices.shuffled()
}

/// Brazilian Portuguese counterpart of PracticeCorpus, with the same IDs and
/// four skills. Wording is frozen: recordings exist once a set is shared.
enum PortugueseCorpus {
    static let version = "pt-BR-v1"

    private static let anchors: [PracticePhrase] = [
        .init(id: "a01", text: "Bom dia, pessoal.", focus: "anchor"),
        .init(id: "a02", text: "Pode mudar a reunião para sexta?", focus: "anchor")
    ]

    private static let closures: [PracticePhrase] = [
        .init(id: "p01", text: "Ponha o mapa no correio, por favor.", focus: "closures"),
        .init(id: "p02", text: "Podemos reservar uma sala maior.", focus: "closures"),
        .init(id: "p03", text: "Falta o botão na parte de baixo.", focus: "closures"),
        .init(id: "p04", text: "Bote um lembrete na minha agenda.", focus: "closures"),
        .init(id: "p05", text: "Guarde uma cópia antes de começar.", focus: "closures"),
        .init(id: "p06", text: "As duas fotos ficaram tremidas.", focus: "closures"),
        .init(id: "p07", text: "O orçamento melhorou bastante.", focus: "closures"),
        .init(id: "p08", text: "Copie a mensagem numa página em branco.", focus: "closures"),
        .init(id: "p09", text: "A gente pode se atrasar um pouco.", focus: "closures"),
        .init(id: "p10", text: "Me avise quando o pacote chegar.", focus: "closures"),
        .init(id: "p11", text: "Posso comprar leite no caminho.", focus: "closures"),
        .init(id: "p12", text: "A impressora está sem papel.", focus: "closures"),
        .init(id: "p13", text: "Dá para inverter a ordem das linhas?", focus: "closures"),
        .init(id: "p14", text: "Me coloca no turno da manhã.", focus: "closures"),
        .init(id: "p15", text: "Eu volto num instante.", focus: "closures"),
        .init(id: "p16", text: "Me mande uma cópia do plano final.", focus: "closures")
    ]

    private static let transitions: [PracticePhrase] = [
        .init(id: "v01", text: "Você viu o escritório novo?", focus: "transitions"),
        .init(id: "v02", text: "Salve o primeiro rascunho nesta pasta.", focus: "transitions"),
        .init(id: "v03", text: "O tempo estava ótimo no litoral.", focus: "transitions"),
        .init(id: "v04", text: "Vamos revisar os números no almoço.", focus: "transitions"),
        .init(id: "v05", text: "Qual vista você prefere?", focus: "transitions"),
        .init(id: "v06", text: "Temos comida suficiente para o fim de semana.", focus: "transitions"),
        .init(id: "v07", text: "O vídeo congela na metade.", focus: "transitions"),
        .init(id: "v08", text: "Abaixe um pouco o volume.", focus: "transitions"),
        .init(id: "v09", text: "Achei alguns pontos para melhorar.", focus: "transitions"),
        .init(id: "v10", text: "Quem cuida dos voluntários?", focus: "transitions"),
        .init(id: "v11", text: "Deixe o envelope perto da porta.", focus: "transitions"),
        .init(id: "v12", text: "A padaria fica logo ali na esquina.", focus: "transitions"),
        .init(id: "v13", text: "A lista completa está logo abaixo.", focus: "transitions"),
        .init(id: "v14", text: "Deixe a sopa mais alguns minutos.", focus: "transitions"),
        .init(id: "v15", text: "Obrigado por resolver a viagem.", focus: "transitions"),
        .init(id: "v16", text: "O voo foi melhor do que eu esperava.", focus: "transitions")
    ]

    private static let numbers: [PracticePhrase] = [
        .init(id: "n01", text: "Podemos começar às nove e meia?", focus: "numbers"),
        .init(id: "n02", text: "Preciso de dois ingressos para o show.", focus: "numbers"),
        .init(id: "n03", text: "O primeiro trem sai às seis e quinze.", focus: "numbers"),
        .init(id: "n04", text: "Faltam quinze minutos para as oito.", focus: "numbers"),
        .init(id: "n05", text: "Mude a data para o dia três de maio.", focus: "numbers"),
        .init(id: "n06", text: "Tem doze pessoas na chamada.", focus: "numbers"),
        .init(id: "n07", text: "Isso custa vinte reais por mês.", focus: "numbers"),
        .init(id: "n08", text: "Faltam três semanas.", focus: "numbers"),
        .init(id: "n09", text: "O total deu quinze reais.", focus: "numbers"),
        .init(id: "n10", text: "O total deu cinquenta reais.", focus: "numbers"),
        .init(id: "n11", text: "Me encontre na plataforma quatro.", focus: "numbers"),
        .init(id: "n12", text: "A sala sete fica no térreo.", focus: "numbers"),
        .init(id: "n13", text: "O placar final foi dois a um.", focus: "numbers"),
        .init(id: "n14", text: "Deixe um intervalo de dez minutos.", focus: "numbers"),
        .init(id: "n15", text: "Coloque um timer de quinze minutos.", focus: "numbers"),
        .init(id: "n16", text: "Coloque um timer de cinquenta minutos.", focus: "numbers")
    ]

    private static let contrasts: [PracticePhrase] = [
        .init(id: "c01", text: "Consigo ir na segunda.", focus: "contrast"),
        .init(id: "c02", text: "Não consigo ir na segunda.", focus: "contrast"),
        .init(id: "c03", text: "Inclua o último parágrafo, por favor.", focus: "contrast"),
        .init(id: "c04", text: "Remova o último parágrafo, por favor.", focus: "contrast"),
        .init(id: "c05", text: "Devemos enviar a atualização hoje.", focus: "contrast"),
        .init(id: "c06", text: "Não devemos enviar a atualização hoje.", focus: "contrast"),
        .init(id: "c07", text: "Mostre as notas da semana passada.", focus: "contrast"),
        .init(id: "c08", text: "Mostre as datas da semana passada.", focus: "contrast"),
        .init(id: "c09", text: "É o arquivo que eu procurava.", focus: "contrast"),
        .init(id: "c10", text: "Não é o arquivo que eu procurava.", focus: "contrast"),
        .init(id: "c11", text: "A porta da frente está trancada?", focus: "contrast"),
        .init(id: "c12", text: "A porta da frente está destrancada?", focus: "contrast"),
        .init(id: "c13", text: "Deixe a luz acesa por enquanto.", focus: "contrast"),
        .init(id: "c14", text: "Deixe a luz apagada por enquanto.", focus: "contrast"),
        .init(id: "c15", text: "Vou conferir os horários do trem.", focus: "contrast"),
        .init(id: "c16", text: "Vou conferir os horários do voo.", focus: "contrast")
    ]

    static let all = anchors + closures + transitions + numbers + contrasts

    static func session(excluding previous: Set<String> = []) -> [PracticePhrase] {
        practiceSet(from: [closures, transitions, numbers, contrasts], extras: all, excluding: previous)
    }
}

/// One reader language's prompts. The reader must have been trained to write
/// the language, so prompts follow the bundled model rather than the interface.
struct PracticeScript {
    let language: String
    let version: String
    let all: [PracticePhrase]
    let session: (_ excluding: Set<String>) -> [PracticePhrase]

    static let english = PracticeScript(language: "en", version: PracticeCorpus.version,
                                        all: PracticeCorpus.all, session: PracticeCorpus.session(excluding:))
    static let portuguese = PracticeScript(language: "pt-BR", version: PortugueseCorpus.version,
                                           all: PortugueseCorpus.all, session: PortugueseCorpus.session(excluding:))

    static func forLanguage(_ code: String) -> PracticeScript {
        code.lowercased().hasPrefix("pt") ? portuguese : english
    }

    /// Nil when a submission is empty, mixes languages or contains an unknown phrase.
    static func forPhrases(_ phrases: [PracticePhrase]) -> PracticeScript? {
        [english, portuguese].first { script in !phrases.isEmpty && phrases.allSatisfy(script.all.contains) }
    }
}
