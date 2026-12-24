# FaleMenos

**Ditado silencioso em português para Mac.** O FaleMenos lê seus lábios pela câmera e mostra o texto enquanto você fala. O microfone permanece desligado.

Apple silicon · macOS 14 ou posterior · interface em português do Brasil

Este é um fork independente de [Speechless](https://github.com/andytyler/speechless), de Andy Tyler, sob a [licença MIT](LICENSE). O projeto original está em inglês. Este repositório mantém a adaptação para português, a calibração e a avaliação local.

> **Leitura labial em português disponível para uso local não comercial.** O leitor experimental
> [VSR-PT de Yeo e colaboradores](https://github.com/JeongHun0716/vsr-low) reconhece português diretamente
> pelo vídeo, sem áudio nem tradução. Ele pode omitir palavras, trocar nomes e alterar o sentido da frase.
> Revise o texto antes de enviá-lo. Os pesos são para português geral, sem garantia específica para o Brasil.
> A interface, as 66 frases de prática e as regras de comparação estão em pt-BR.
>
> Os pesos do VSR-PT seguem a [licença não comercial do projeto de origem](https://github.com/JeongHun0716/vsr-low/blob/main/LICENSE).
> Veja os [resultados do VSR-PT e do primeiro treino do FLARE em pt-BR](docs/modelo-pt-BR.md#resultados-do-piloto).

## Experimente

1. Compile o app (veja [Compilar localmente](#compilar-localmente)) e abra-o. Em **Ajustes do Sistema → Privacidade e Segurança → Controle do Dispositivo e Acesso a Dados**, ative o FaleMenos. Antes do macOS 27, o painel se chama **Acessibilidade**. Permita o acesso à câmera quando o macOS pedir.
2. Confira o idioma do leitor no menu. Clique num campo de texto e segure a tecla <kbd>Option ⌥</kbd> direita. Quando a gota prateada ficar vermelha, fale bem baixinho. Mantenha o rosto no enquadramento e mova os lábios naturalmente.
3. Solte para colar no cursor. Pressione **Esc** para cancelar.

É a tecla Option física do lado direito do teclado, independentemente do idioma do macOS.

**Pontuação automática** vem ligada. Desligue-a no menu do FaleMenos, junto com efeitos sonoros e resposta tátil.

**Se a permissão travar**, mantenha a lista de apps aberta nos Ajustes. Não é preciso desinstalar o FaleMenos.

1. Selecione o FaleMenos na lista e clique em **−**. Se ele já estiver fora da lista, pule esta etapa.
2. Na tela de configuração do FaleMenos, clique em **Mostrar FaleMenos.app no Finder**.
3. Arraste o app selecionado no Finder para a lista nos Ajustes.
4. Ative o FaleMenos e clique em **Avançar** na tela de configuração.

## Calibração e precisão

No menu, abra **Teste livre e prática…**. Segure a Option direita para cada frase, aguarde o sinal vermelho, fale e solte a tecla.

1. **Calibrar meus lábios** ajusta a sensibilidade para detectar o início e o fim da fala. São seis frases. Apenas o limite de movimento fica salvo. Para desfazer, use **Restaurar padrão**.
2. **Correção contextual** aparece no menu do VSR-PT. Ela escolhe entre leituras próximas do modelo com base em combinações de duas e três palavras em português. Só o texto final pode mudar. Confira o resultado antes de enviar.
3. **Medir precisão** usa outras seis frases, sempre as mesmas. O app mostra a taxa de erro por palavra (WER) original e a que você teria com correção, mesmo que a opção esteja desligada. As frases ficam na memória até você sair da tela. O app salva os totais do último teste e se o perfil pessoal estava ativo. Compare um teste antes e outro depois da calibração sob a mesma iluminação.

A WER soma trocas, omissões e inserções e divide pelo total de palavras esperadas. Menor é melhor. Uma leitura vazia com rosto detectado conta como omissão de toda a frase. Acentos contam. A comparação ignora pontuação e maiúsculas. A prática guiada, que aceita novas tentativas, usa regras mais flexíveis e não entra na métrica.

Clique no número de uma frase para investigar os erros. Se o VSR-PT manteve a leitura, o relatório indica se havia outra opção próxima com menos erros. O app só compara as alternativas com a frase esperada depois da leitura, sem mudar a nota. Se uma pausa dividiu a frase em vários trechos ou o leitor só entregou uma prévia, essa comparação fica indisponível. As alternativas não são salvas.

### Treino pessoal experimental

O VSR-PT permite ajustar o reconhecimento aos seus movimentos. Essa etapa é opcional e pode aumentar os erros. O primeiro ensaio com vídeo público não demonstrou ganho de precisão.

1. Faça um teste em **Medir precisão** sem o perfil ativo.
2. Abra **Treino pessoal** e escolha **Treinar e ativar**. Diga cada uma das seis frases de treino como está escrita. Se errar, use Esc antes de soltar a tecla. Evite pausas longas no meio da frase.
3. Ao concluir, faça outro teste com a mesma câmera e iluminação. O relatório indica se o perfil estava ativo em cada teste. Repita para verificar se o efeito se mantém.
4. Em **Treino pessoal**, use **Desativar** para voltar ao leitor padrão ou **Apagar perfil** para excluir o arquivo. Um novo treino concluído substitui o perfil anterior.

O treino usa apenas a câmera e acontece no Mac. Os vídeos não são gravados nem enviados. O arquivo `~/Library/Application Support/FaleMenos/Personal/vsr-pt-v1.json` guarda os ajustes numéricos e o estado de ativação. Trate-o como dado pessoal. Cancelar antes de concluir descarta os ajustes parciais. O ditado e o teste de precisão não alimentam o treino.

## Mãos livres

Toque duas vezes na **Option ⌥ direita**. A gota prateada se solta da notch e permanece enquanto você dita. Toque mais uma vez para terminar.

## O que fica no seu Mac

O FaleMenos lê seus lábios e pontua o texto no seu Mac. Ele não guarda histórico de ditado. Sua área de transferência e o app onde você cola podem reter o texto.

**Teste livre** deixa você tentar uma frase sem salvar nem colar nada.

**Praticar seis frases** sorteia seis frases de um conjunto de 66 e confere suas palavras neste Mac, pedindo outra tentativa quando não conferem. Neste fork, **nenhum clipe é enviado a lugar nenhum**: o envio ao servidor do autor original está desligado, porque aquele servidor só aceita o corpus em inglês dele. O idioma das frases acompanha o leitor escolhido na compilação.

---

## Compilar localmente

Use as ferramentas de linha de comando do Xcode com Swift 5.10 ou posterior e Python 3.12 arm64 nativo.

### Português experimental (VSR-PT)

Feche o Speechless ou o Speechless PT antes de usar o atalho. O FaleMenos tem seu próprio identificador
`com.github.fonsecajr.falemenos`. Conceda as permissões a essa cópia quando o macOS solicitar.

```sh
./script/setup_runtime.sh
PY="$HOME/Library/Application Support/FaleMenos/Runtime/bin/python3"
"$PY" -B script/convert_vsr_pt.py
./script/build_and_run.sh --standalone dist/pt
open dist/pt/FaleMenos.app
```

A conversão baixa o checkpoint de 965 MB, o vocabulário, a licença, o rastreador e a pontuação. Verifica
o SHA-256 antes de carregar os pesos e confere o pacote contra `script/vsr-pt.sha256`. Para reaproveitar
o checkpoint, passe `--source /caminho/pt_mted_vox_avs_wer_47.9.pth`. A saída é `.build/vsr-pt`.
O pacote local em `dist/pt/FaleMenos.app` inclui o leitor, o Python 3.12 e as bibliotecas. O ambiente
virtual serve para a compilação. Se o Python de origem depender de uma instalação externa, o script
baixa e verifica o CPython portátil. Depois de pronto, o app funciona offline. A calibração e o perfil
continuam separados para que as atualizações os preservem.

Na primeira compilação com `--standalone`, o script cria uma identidade local exclusiva em
`~/Library/Developer/FaleMenos/Signing`. A chave privada e a senha ficam nessa pasta restrita ao usuário.
Preserve-a entre compilações e não a compartilhe. A assinatura usa um chaveiro temporário, sem mudar
a confiança do sistema. Trocar a assinatura pode exigir nova autorização. O certificado local serve
apenas para este Mac. A distribuição continua restrita ao fluxo do FLARE com Developer ID.

Para atualizar, use `./script/build_and_run.sh --standalone .build/atualizacao` com um destino novo.
O script verifica a integridade e a assinatura antes de terminar. Feche o app, arquive a cópia anterior
em ZIP e substitua-a pela nova no mesmo caminho. Evite manter duas cópias descompactadas.
O modo de desenvolvimento `SPEECHLESS_SIGN_IDENTITY=- ./script/build_and_run.sh` usa o Python externo
e assinatura ad hoc. Ele se recusa a sobrescrever uma instalação independente.

### Testes

```sh
PY="$HOME/Library/Application Support/FaleMenos/Runtime/bin/python3"
TEST_VSR_PT_DIR="$PWD/.build/vsr-pt" "$PY" -B -m unittest discover -s Tests/Engine
TEST_PUNCTUATION_DIR="$PWD/.build/vsr-pt" TEST_TRAINING=1 "$PY" -B -m unittest discover -s Tests/Script
SPEECHLESS_TEST_FLARE_DIR="$PWD/.build/vsr-pt" swift test
```

Os testes Swift exigem XCTest (Xcode completo). O teste de treino usa pesos aleatórios e vídeo sintético.
Para incluir o teste de pontuação inglesa em `Tests/Engine`, forneça `TEST_PUNCTUATION_DIR` com o pacote inglês.

Para verificar a calibração e os cálculos sem câmera e sem XCTest, execute

```sh
swiftc -parse-as-library -module-name FaleMenosCheck -o .build/check-personalization \
  $(find Sources -name '*.swift' ! -name 'FaleMenosApp.swift') script/CheckPersonalization.swift
.build/check-personalization
```

As variáveis de compilação `SPEECHLESS_*` foram mantidas por compatibilidade com os scripts do projeto original.

### Inglês (FLARE original)

Depois de configurar o ambiente, execute `"$PY" -B script/convert_flare.py` para baixar e converter o
[checkpoint original](https://huggingface.co/Anony94/FLARE-checkpoints/tree/4274a85d71186eda7ac425e13e0de27596b3265a)
de 4,85 GB. Selecione-o com `SPEECHLESS_FLARE_DIR="$PWD/.build/flare-large-mit" ./script/build_and_run.sh`.

### FLARE próprio em português do Brasil

Depois de [treinar e empacotar um leitor](docs/modelo-pt-BR.md), aponte a compilação para ele:

```sh
SPEECHLESS_FLARE_DIR="$PWD/.build/flare-pt-BR" \
SPEECHLESS_FLARE_DIGESTS="$PWD/.build/flare-pt-BR.sha256" ./script/build_and_run.sh
```

O idioma vem do `manifest.json` do pacote. O app o lê para escolher as frases de prática e o motor o anuncia no evento `ready`.

## Empacotar uma versão

Instale zstd e dmgbuild 2.0.0. Escolha a sua própria identidade Developer ID Application com `SPEECHLESS_SIGN_IDENTITY` e o seu perfil de Chaves com `SPEECHLESS_NOTARY_PROFILE`. Use uma pasta nova fora do checkout.

```sh
export SPEECHLESS_STAGE="$(mktemp -d /private/tmp/falemenos.XXXXXXXX)/Build.noindex"
export SPEECHLESS_RUNTIME="$SPEECHLESS_STAGE/Runtime"
python3.12 script/prepare_runtime.py "$SPEECHLESS_RUNTIME"
./script/distribute.sh assemble
./script/distribute.sh image
./script/distribute.sh submit
./script/distribute.sh staple
```

O último passo espera a Apple, grava o tíquete e verifica a imagem de disco e o app com o Gatekeeper.

## Licença

O código do FaleMenos mantém a [licença MIT do Speechless](LICENSE). [Créditos e termos de terceiros](THIRD_PARTY.md) cobrem as dependências e os modelos embutidos. A licença do código não substitui os termos dos modelos e dados de terceiros.

[Website original](https://speechless.ajt.dev/) · [Lançamentos originais](https://github.com/andytyler/speechless/releases) · [Fale com o autor original](https://x.com/Andy_AJT)
