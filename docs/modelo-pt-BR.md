# Como o FaleMenos lê lábios em português

## Leitor disponível para uso local

O fork oferece dois caminhos para português. O **VSR-PT** já vem treinado em português geral.
O **FLARE pt-BR** teve um primeiro treino piloto. Ainda precisa de muito mais vídeos transcritos.
Veja [como escolher e compilar](../README.md#compilar-localmente).

O [checkpoint português de Yeo et al.](https://github.com/JeongHun0716/vsr-low/tree/0114f5f1248a55507c551ed88a69bb978ec9f126)
foi treinado com 420 horas de mTEDx, VoxCeleb2 e AVSpeech. Os autores relatam 47,89% de erro de palavras
no mTEDx. Essa medida é do sistema original. A precisão do fork na câmera de um Mac ainda não foi medida.
O projeto publica a licença [CC BY-NC 4.0](https://github.com/JeongHun0716/vsr-low/blob/main/LICENSE).
O script de distribuição exclui esse pacote e a compilação local mantém os créditos e a licença.

O motor seleciona o leitor pelo campo `decoder` do manifesto. Com `vsr-pt`, o arquivo
`Engine/vsr_pt.py` recebe os mesmos recortes alinhados do Speechless e usa só a boca, em tons de cinza,
a 25 quadros por segundo. O centro de 88 × 88 pixels é normalizado com média 0,421 e desvio 0,165.
Uma convolução temporal e uma ResNet-18 extraem os movimentos. Um Conformer de 12 camadas os contextualiza.
O Transformer de seis camadas combina sua pontuação com a de alinhamento temporal (CTC), com pesos de 90% e 10%.
A busca usa 4 hipóteses para prévias e finalização rápida e 10 para refinamento. O dicionário contém 1.001
entradas entre os símbolos de branco e fim. O modelo gera português diretamente e a pontuação vem depois.

## Resultados do piloto

Usamos os vídeos públicos de [Freddie](https://commons.wikimedia.org/wiki/File:WIKITONGUES-_Freddie_speaking_Portuguese.webm)
(com [legendas em português](https://commons.wikimedia.org/wiki/TimedText:WIKITONGUES-_Freddie_speaking_Portuguese.webm.pt.srt))
e [Diego](https://commons.wikimedia.org/wiki/File:WIKITONGUES-_Diego_speaking_Portuguese,_English,_Spanish,_French,_Italian,_and_German.webm)
do Wikitongues. Os vídeos, os recortes e os pesos do piloto ficam fora do repositório.

**VSR-PT.** Avaliamos 40 clipes de Freddie, com 423 palavras de referência. Houve 247 erros
(58,39% de WER) tanto na leitura original quanto com a correção contextual. Nenhuma alternativa
passou pelos filtros. A correção considera apenas hipóteses próximas do modelo que diferem em uma
palavra e têm apoio nas sequências de duas e três palavras do Common Voice. O script
`script/build_context_pt.py` reproduz essas contagens. Este teste não demonstrou ganho de precisão.

Para repetir a comparação sobre os recortes preparados na seção 4, use o comando abaixo.
O nome `train` se refere à divisão usada no piloto do FLARE. O VSR-PT não foi ajustado nesses clipes.

```sh
python3.12 script/evaluate_context_pt.py --data data --split train --pack .build/vsr-pt --beam 10
```

**FLARE pt-BR.** Usamos os mesmos 40 clipes (cerca de 3,5 minutos) para treinar o decoder com
o encoder original congelado. O vocabulário veio do texto em português do Common Voice e das
transcrições de treino. Reservamos a abertura do vídeo de Diego (5,8 segundos, 13 palavras) para
validação. Após 32 passos em CPU, a WER de validação foi de 100%. O piloto confirmou que o
treino produz pesos, mas o resultado ainda é inadequado para ditado. Para repetir essa configuração,
adicione os seguintes argumentos ao comando de treino da seção 4.

```sh
--device cpu --steps 32 --warmup 5 --hold 7 --freeze 32 --validate-every 32 --max-frames 190 --threads 2 --lr 0.0003
```

Os leitores foram avaliados em falantes e trechos diferentes. Os resultados não permitem comparar os
dois modelos nem estimar o desempenho na câmera. A calibração do app ajusta o limite de movimento
para detectar fala, que não é usado na avaliação de recortes prontos. Para medir no seu Mac,
use **Medir precisão** conforme o [guia de calibração](../README.md#calibração-e-precisão).

As seções seguintes descrevem o caminho alternativo com FLARE.

## 1. De cada quadro da câmera até o texto

O app envia cada quadro da câmera como JPEG para um processo Python, `Engine/live.py`, que faz tudo na memória
e sem tocar em disco.

1. **Rastreamento.** O MediaPipe Face Landmarker acha 478 pontos do rosto em cada quadro (`Engine/flface.py`).
2. **Alinhamento.** Quatro âncoras (centro de cada olho, base do nariz e centro da boca) são levadas por uma
   transformação de similaridade a posições de referência numa tela de 256 × 256 (`Engine/flcrops.py`). As
   âncoras são suavizadas ao longo de 12 quadros. Daí saem dois recortes em tons de cinza de 96 × 96: a boca e
   o rosto inteiro. Os pontos de referência ficam em `manifest.json`, no pacote do leitor.
3. **Reamostragem.** Os quadros chegam a cerca de 30 por segundo e viram 25 por segundo, com no máximo 490.
4. **Encoder FLARE Large** (`Engine/flare/encoder.py`). Cerca de 342 milhões de parâmetros. Cada recorte passa
   por um frontend ConvNeXt 3D, os dois resultados são projetados em 768 dimensões e juntam-se a um terceiro
   fluxo, o de áudio, que aqui é sempre zero. Um Conformer de 18 camadas devolve um vetor de 768 números por
   quadro. É aqui que está quase todo o conhecimento de "como os lábios formam sons".
5. **Decoder** (`Engine/flare/small_decoder.py`). Um Transformer de 6 camadas, cerca de 58 milhões de parâmetros,
   que gera o texto passo a passo com busca em feixe (`Engine/fast_beam.py`): 4 hipóteses nas prévias que
   aparecem enquanto você fala e 10 no resultado final. Ele pode escrever no máximo uma subpalavra a cada três
   quadros, mais oito.
6. **Vocabulário.** O decoder só sabe escrever 1.000 símbolos: quatro de controle (`<s>`, `<pad>`, `</s>`, `<unk>`)
   e 996 subpalavras do arquivo `Engine/flare/dict.wrd.txt`, feitas pelo SentencePiece. "▁the" é a palavra
   *the*; "ing" é um pedaço que completa outra palavra. É um vocabulário aberto de subpalavras, não uma lista
   fechada de frases, mas todo ele é ASCII: letras de `a` a `z`, dígitos e `/ < > { }`.
7. **Pontuação e maiúsculas** (`Engine/punctuation.py`). O leitor devolve letras minúsculas sem pontuação. Um
   modelo ONNX pequeno da série 1-800-BAD-CODE acrescenta ponto final, vírgula, interrogação e maiúsculas, sem
   nunca trocar uma palavra.

## 2. Por que o FLARE original não entende português

O FLARE é o modelo de *Learning Visual Speech Representations via Cross-Modal Distillation and Joint Face-Lip
Modeling* (Zhang e outros, NeurIPS 2026). Ele foi pré-treinado e depois ajustado **só com vídeo em inglês**:
cerca de 4.966 horas entre LRS2, LRS3, VoxCeleb2, AVSpeech e AVYT, com transcrições do Whisper. O artigo não
tem nenhum experimento multilíngue nem transferência para outro idioma.

Há duas barreiras independentes:

- **O decoder não tem as letras.** Não existe subpalavra com "ã", "ç" ou "é". Por melhor que o encoder visse
  lábios em português, o decoder não tem como escrever "não".
- **Os pesos nunca viram português falado.** O encoder aprendeu a distinguir os sons do inglês pelo movimento
  da boca. Boa parte disso serve para qualquer idioma, mas a sintonia fina com a língua não existe.

Na receita oficial de ajuste fino do FLARE, o decoder é sempre criado do zero e só o encoder é reaproveitado.
É exatamente o que este fork faz.

## 3. O que já está pronto neste fork

| Parte | Estado |
| --- | --- |
| Interface, menus, avisos, descrição da câmera | Traduzidos para português do Brasil |
| Nomes dos painéis dos Ajustes do Sistema | Os oficiais da Apple em pt-BR, lidos do próprio macOS |
| Motor: pacotes de idioma | O `manifest.json` do leitor declara `language`, `dictionary` e o par de arquivos de pontuação |
| Motor: pontuação com acentos | Palavras como "você" e "ação" agora são pontuadas; antes só letras ASCII passavam |
| Motor: treino em lotes | Encoder e decoder aceitam máscara de preenchimento, sem alterar a inferência |
| Pontuação em português | Modelo `punctuation_fullstop_truecase_romance` (Apache-2.0) fixado por hash e testado no `Punctuator` |
| Frases de prática | 66 frases em pt-BR (`pt-BR-v1`), com regras que ignoram acentos e leem números por extenso como dígitos |
| Seleção de idioma | O app lê o idioma do pacote embarcado e escolhe o corpus e os avisos de acordo |
| Preparo de dados | `script/prepare_portuguese.py` |
| Vocabulário | `script/build_vocabulary.py` |
| Treinamento | `script/train_portuguese.py` |
| Empacotamento | `script/pack_portuguese.py` e suporte no `script/build_and_run.sh` |
| Pesos VSR-PT | Disponíveis para uso experimental não comercial via `script/convert_vsr_pt.py` |
| Pesos FLARE em pt-BR | Piloto local concluído, ainda inadequado para ditado |

O menu informa o idioma do leitor. Os pacotes `pt` e `pt-BR` usam a prática em português brasileiro.
O pacote FLARE original usa as frases inglesas.

## 4. Como treinar o FLARE em português

### 4.1 Dados

É o gargalo. Não há um corpus público de lábios em português do Brasil comparável ao LRS3. O que existe:

| Recurso | Tamanho | Transcrições | Licença | Observações |
| --- | --- | --- | --- | --- |
| [MultiVSR](https://github.com/Sindhu-Hegde/multivsr) (Oxford VGG) | Cerca de 1.500 h de português | Automáticas, Whisper Large-v3 | Metadados MIT | Só metadados no Hugging Face; os vídeos são do YouTube e baixados por script, então somem com o tempo |
| [mTEDx](https://www.openslr.org/100/) | 93 h | Humanas | CC BY-NC-ND 4.0 | Só o áudio é distribuído |
| [MuAViC](https://github.com/facebookresearch/muavic) | 153 h | Humanas | CC BY-NC 4.0 | Repositório arquivado |
| Rótulos de [Yeo e outros](https://github.com/JeongHun0716/Visual-Speech-Recognition-for-Low-Resource-Languages) | 329 h de AVSpeech | Automáticas | CC BY-NC 4.0 | Os vídeos vêm de outras fontes |

Todos marcam o idioma apenas como `pt`: não se sabe a divisão entre português do Brasil e de Portugal, e é
preciso filtrar isso você mesmo. Transcrições automáticas carregam erro (o Whisper erra cerca de 12% das
palavras no mTEDx em português, medido contra transcrições humanas).

A alternativa é gravar os próprios dados, com consentimento: uma câmera por pessoa, frases variadas e o texto
exato de cada clipe. A tela "Praticar seis frases" já foi desenhada para isso no projeto original.

### 4.2 Preparar os recortes

Um manifesto em JSON lines descreve cada clipe: `id`, `video`, `text` e, opcionalmente, `start`, `end` e
`speaker`.

```json
{"id": "c0001", "video": "videos/c0001.mp4", "start": 12.4, "end": 16.1, "text": "pode mudar a reunião para sexta", "speaker": "p17"}
```

```sh
python3.12 script/prepare_portuguese.py --manifest clips.jsonl --flare .build/flare-large-mit --out data
```

O script amostra cada clipe a 25 quadros por segundo, rastreia o rosto e alinha os recortes com as mesmas
âncoras, tela de referência e suavização do leitor ao vivo. Se o treino e a inferência não usarem o mesmo
alinhamento, a precisão cai. Clipes sem rosto estável são descartados e contados. Escreva números como são
falados ("vinte reais", não "R$ 20"). Com `speaker`, a validação fica sem nenhum falante do treino.

O rastreamento roda num processo só, a algumas vezes a velocidade real. Divida um manifesto grande por falante
e rode várias cópias.

### 4.3 Vocabulário

```sh
python3.12 script/build_vocabulary.py --transcripts data/train.wrd --heldout data/valid.wrd --out data/spm
```

Treina um modelo SentencePiece unigram no texto do treino, como o FLARE fez com o do LRS3. O padrão são 1.020
subpalavras, que com os quatro símbolos de controle somam 1.024, múltiplo de oito. A cobertura de caracteres é
total, então os acentos entram. O script se recusa a terminar se alguma letra do treino ficar sem subpalavra e
avisa sobre letras que só aparecem na validação: cada uma delas vira `<unk>` e o treinamento rejeita o clipe.
Todo o alfabeto precisa aparecer no texto de treino.

### 4.4 Treinar

```sh
python3.12 script/train_portuguese.py --data data --spm data/spm --flare .build/flare-large-mit --out runs/pt-BR
```

A receita segue a do FLARE: o encoder parte dos pesos em inglês e fica congelado por um tempo (`--freeze`), o
decoder nasce do zero com a inicialização do fairseq, perda de entropia cruzada com suavização de rótulos 0.1,
Adam (0.9, 0.98), regime de aprendizado em três fases e corte de gradiente em 5. A validação mede a taxa de
erro de palavras com decodificação gulosa, e o melhor resultado é exportado em FP16.

| Parâmetro | Padrão | Observação |
| --- | --- | --- |
| `--steps` | 40.000 | O FLARE usou 180.000 atualizações em 8 A100 para 4.966 h |
| `--freeze` | 2.000 | Só o decoder treina antes disso; valor inicial sem calibração. O FLARE congelou o encoder na primeira metade dos 180 mil |
| `--lr` / `--encoder-lr` | 1e-3 / 1e-5 | Decoder novo aprende rápido; o encoder só se ajusta |
| `--max-frames` | 1.600 | Quadros por lote, com preenchimento |
| `--max-seconds` | 17,8 | Onde a captura ao vivo encerra uma frase |

Em CUDA usa bf16 automaticamente. Em MPS e CPU roda em FP32: serve para testar, não para treinar de verdade.
Sem `encoder.safetensors` na pasta `--flare`, o treino parte de pesos aleatórios e serve só para conferir o
caminho. Retome com `--resume runs/pt-BR/state.pt`.

### 4.5 Empacotar e compilar

```sh
python3.12 script/pack_portuguese.py assemble --run runs/pt-BR --flare .build/flare-large-mit --out .build/flare-pt-BR
SPEECHLESS_FLARE_DIR="$PWD/.build/flare-pt-BR" \
SPEECHLESS_FLARE_DIGESTS="$PWD/.build/flare-pt-BR.sha256" ./script/build_and_run.sh
```

O pacote traz os pesos, o `dict.wrd.txt`, o rastreador facial, o modelo de pontuação e um `manifest.json` com
`"language": "pt-BR"`. O `assemble` confere tudo e grava a lista de hashes ao lado. Ao abrir o app, a tela de
prática passa às 66 frases em português e o aviso some sozinho.

### 4.6 O que esperar

A leitura labial em português está bem atrás da inglesa. O melhor resultado publicado sem áudio é de cerca de
34% de erro de palavras em dados da web (MultiVSR) e 45% no mTEDx, contra 13% a 16% do FLARE em inglês.
Planeje o primeiro leitor para ditado curto e simples, com revisão do usuário.

## 5. O que os lábios não mostram em português

Parte do som de uma palavra é feita dentro da boca, sem movimento visível. Em português, estes grupos de
fonemas parecem iguais na imagem, entre os que de Barros, Freire e Deep (JASA, 2002) levantaram:

- `/t/`, `/d/`, `/n/`: **ta**, **da**, **na**
- `/p/`, `/b/`, `/m/`: **pa**, **ba**, **ma**
- `/s/`, `/z/`: **sa**, **za**
- `/f/`, `/v/`: **fa**, **va**

As vogais nasais são o caso mais desconfortável: a nasalidade é feita no véu palatino, invisível, então
"pão" e "pau" têm a mesma imagem. (Essa é uma dedução de fonética; não há artigo de leitura labial em
português que a meça.) Um decoder treinado em bastante texto acerta pela probabilidade da língua, e um modelo
de linguagem em português na decodificação seria o próximo ganho natural.

As regras de correspondência da prática já levam isso em conta: acentos são ignorados ("não" é igual a "nao"),
porque são inaudíveis nos lábios, mas negação, ordem e repetição de palavras continuam importando.

## 6. Decisões que são suas

1. **Dados.** MultiVSR é o único volume grande, mas são vídeos de YouTube cujos direitos você precisa avaliar
   antes de distribuir um modelo treinado com eles, e sem a separação Brasil/Portugal.
2. **Identidade do app.** O FaleMenos usa `com.github.fonsecajr.falemenos` e a pasta
   `~/Library/Application Support/FaleMenos`. O macOS pode pedir permissões novamente.
3. **Servidor de prática.** O envio de clipes está desligado em `Resources/Practice.plist`. Para coletar no seu
   próprio servidor, adicione um endpoint `https` terminado em `/v1/practice`.
4. **Licença do FLARE.** O repositório do Hugging Face declarava os pesos como CC BY-NC 4.0 e passou a MIT em
   22 de dezembro de 2026, na véspera do lançamento do Speechless. O artigo diz que LRS2 e AVYT, cerca de um
   terço das horas, são de uso não comercial e entraram no ajuste fino. Para uso comercial, confirme por
   escrito com os autores do FLARE.

## 7. Fontes

- Artigo do FLARE: [arXiv 2610.19559](https://arxiv.org/abs/2610.19559)
- Código do FLARE: [jxzhanggg/FLARE](https://github.com/jxzhanggg/FLARE)
- Pesos: [Anony94/FLARE-checkpoints](https://huggingface.co/Anony94/FLARE-checkpoints)
- MultiVSR: [artigo](https://www.robots.ox.ac.uk/~vgg/publications/2025/Prajwal25/prajwal25.pdf),
  [dados](https://huggingface.co/datasets/sindhuhegde/multivsr)
- Leitura labial para idiomas com poucos recursos: [Yeo e outros, arXiv 2309.08535](https://arxiv.org/abs/2309.08535)
- Pontuação: [1-800-BAD-CODE/punctuation_fullstop_truecase_romance](https://huggingface.co/1-800-BAD-CODE/punctuation_fullstop_truecase_romance)
- Visemas do português: de Barros, Freire e Deep, *JASA* 112 (2002), doi 10.1121/1.4779281
