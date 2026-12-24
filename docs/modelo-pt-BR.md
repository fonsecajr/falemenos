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

Em 33 dos 40 clipes, o leitor gerou pelo menos uma alternativa próxima. Em 14, alguma delas
tinha menos erros. Mesmo escolhendo sempre a melhor com a transcrição em mãos, ainda restariam
229 erros em 423 palavras (54,14% de WER) e apenas um clipe exato. Esse é o limite teórico
desse conjunto de opções, medido depois da leitura. O ditado não tem acesso à transcrição.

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

## Enquadramento, perfil pessoal e modelo de linguagem

O [artigo do MultiVSR, tabela III](https://www.robots.ox.ac.uk/~vgg/publications/2025/Prajwal25/prajwal25.pdf)
relata WER de 45,25% em português no mTEDx após ajuste, contra 47,89% de Yeo e colaboradores.
O [código de inferência](https://github.com/Sindhu-Hegde/multivsr/tree/af28d8c4b687ee7e41942732eb240e0cdfff3ccd)
usa dois arquivos que somam 4,45 GB e outro processamento de vídeo. Esse resultado publicado
não mede o desempenho do pacote público na câmera do Mac. O MultiVSR ainda não foi executado no app.
A [análise do pacote e do vídeo em português](#viabilidade-do-multivsr-no-mac) separa o tamanho
do download da memória necessária para inferência.
O [LMD-VSR](https://github.com/JeongHun0716/lmd-vsr#pretrained-models) relata 69,3% para o sistema
visual em português. O número de 37,4% da outra tabela corresponde ao componente LMDecoder.

Com o VSR-PT, medimos o efeito do tamanho da região central na mesma sequência de 40 clipes
de Freddie. O modelo sempre recebe 88 × 88 pixels. Os outros tamanhos são redimensionados.

| Região | Erros em 423 palavras | WER |
| --- | --- | --- |
| 76 × 76 | 261 | 61,70% |
| 88 × 88 (padrão) | 247 | 58,39% |
| 96 × 96 | 249 | 58,87% |

Uma tentativa de centralizar a boca em meio pixel, refazendo os recortes a partir do vídeo,
resultou em 256 erros. Mantivemos o arredondamento original. A captura VSR-PT agora transforma
apenas a região dos lábios, replica os pixels na borda da imagem e dispensa a segunda imagem
do rosto usada pelo FLARE. Os avisos na prática distinguem distância, ângulo e posição.

**Treino pessoal.** Com consentimento, o app envia cada uma de seis frases de treino ao processo
local. Para cada exemplo, `Engine/personal_pt.py` segmenta o texto com o dicionário do VSR-PT,
calcula a perda CTC e dá um passo de gradiente nos ganhos de 768 canais do encoder congelado.
Cada ajuste fica limitado a ±15%. O app guarda a média dos seis ajustes e o estado de ativação
em um diretório privado. As tentativas parciais ficam em memória. Sem perfil ativo, o encoder
usa os valores originais. A avaliação usa outras frases e não fornece o texto esperado ao leitor.

No ensaio com os primeiros seis clipes de Freddie para treino e os 34 restantes para medição,
foram 216 erros em 375 palavras sem perfil (57,60%) e 217 com perfil (57,87%). Quatro clipes
melhoraram e dois pioraram. O teste tem um único falante e **não demonstra ganho geral**.

**Modelo de linguagem.** O experimento de `script/language_pt.py` estima probabilidades de
sequências de um a cinco caracteres a partir do [texto em português do Common Voice](https://github.com/common-voice/common-voice/blob/5a4c810093f785121d45fe2f6c6b034042a1b1b4/server/data/pt/sentence-collector.txt).
Ele reordena as opções próximas, com uma penalidade pela diferença de pontuação visual.
No recorte de 88 pixels houve oito alterações, duas melhores, uma pior e cinco empates.
Os erros passaram de 247 para 246 em 423 palavras (58,16%). O ganho de uma palavra é insuficiente
para ativar esse modelo no ditado. A opção do menu continua usando o corretor conservador.

**Verificação com o recorte final.** Reprocessamos o vídeo com a transformação direta do app,
preservando a ordem, a duração e as transcrições dos 40 clipes. Com o perfil desligado, houve
235 erros em 423 palavras (55,56%) na leitura visual. Com o modelo de caracteres, foram 233
(55,08%). Das sete alterações, duas melhoraram a frase, duas pioraram e três empataram.
O primeiro conjunto tinha 247 erros antes da correção. A nova passagem também refez o rastreamento
e a compressão. A diferença observada nesses clipes de uma pessoa não isola o efeito do recorte
nem prevê o desempenho de outro falante na câmera.

Para repetir os ensaios, use a mesma ordem dos clipes e mantenha o corpus de texto separado das
transcrições de avaliação. A opção `--personal` reserva os seis primeiros exemplos para o ajuste
e descarta o perfil ao sair. Use clipes de um mesmo falante para avaliar personalização.

```sh
for side in 76 88 96; do
  python3.12 script/evaluate_context_pt.py --data data --split train --crop-size "$side"
done
python3.12 script/evaluate_context_pt.py --data data --split train --personal
python3.12 script/evaluate_context_pt.py --data data --split train --lm-corpus pt.txt

# Para verificar o recorte do app, regenere em outra pasta a partir dos vídeos.
python3.12 script/prepare_portuguese.py --manifest clips.jsonl --flare .build/flare-large-mit \
  --out data-vsr --holdout 0.01 --vsr-crop
python3.12 script/evaluate_context_pt.py --data data-vsr --split train --lm-corpus pt.txt
```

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

## Viabilidade do MultiVSR no Mac

Examinei o [código da revisão af28d8c](https://github.com/Sindhu-Hegde/multivsr/tree/af28d8c4b687ee7e41942732eb240e0cdfff3ccd)
e o primeiro MiB de cada arquivo publicado pelos autores. A leitura dos metadados de `archive/data.pkl`
com `pickletools.genops` permite contar os blocos de dados sem executar o pickle. A contagem considera
cada armazenamento uma vez e exclui o estado dos otimizadores.

| Arquivo | Download em bytes | Parte usada por `load_models` | Bytes dos tensores selecionados |
| --- | ---: | --- | ---: |
| [Transformer](https://www.robots.ox.ac.uk/~vgg/research/multivsr/model.pth) | 3.374.308.500 | 515 blocos de `state_dict` | 1.145.077.348 |
| [Extrator VTP](https://www.robots.ox.ac.uk/~vgg/research/vtp-for-lip-reading/checkpoints/extended_train_data/feature_extractor.pth) | 1.079.529.003 | 111 blocos de `module.face_encoder` | 51.845.148 |

Os tensores de inferência somam aproximadamente **1,20 GB**. Isso exclui ativações, cópias durante a
carga, busca de sequências e memória do Python. O carregador original lê os arquivos completos.
Num Mac com 8 GB, vale testar uma conversão separada que guarde só esses tensores antes de medir
o pico de memória e a latência. Os 4,45 GB do download, por si sós, não descartam o modelo.

No Mac, decodifiquei com OpenCV a [amostra portuguesa dos autores](https://github.com/Sindhu-Hegde/multivsr/blob/af28d8c4b687ee7e41942732eb240e0cdfff3ccd/samples/RGI2GUiiL6o-00003.mp4).
São 147 quadros a 25 fps, de 524 × 524 pixels. Converti BGR para RGB, redimensionei para 160 × 160,
recortei os 96 × 96 pixels centrais e normalizei para [0, 1]. O resultado tem forma
`[1, 3, 147, 96, 96]` e ocupa 16.257.024 bytes em float32. A amostra já inclui o rosto rastreado.
O recorte monocromático do VSR-PT não pode alimentar diretamente essa rede. A verificação cobre
a entrada, sem transcrição ou medição de WER pelo MultiVSR.

O [programa de referência](https://github.com/Sindhu-Hegde/multivsr/blob/af28d8c4b687ee7e41942732eb240e0cdfff3ccd/inference.py)
aceita `--lang_id pt` e usa Decord. Há chamadas explícitas a CUDA também em
[models.py](https://github.com/Sindhu-Hegde/multivsr/blob/af28d8c4b687ee7e41942732eb240e0cdfff3ccd/models.py).
Para avaliar o leitor, isole suas dependências do app, valide primeiro em CPU com precisão completa
e compare com MPS. Meça os dois leitores nos mesmos vídeos, com as mesmas referências e sem o
perfil pessoal. Registre WER, latência depois de soltar a tecla e memória máxima. Até essa comparação
e a confirmação dos termos de uso dos pesos, o FaleMenos mantém o VSR-PT.
