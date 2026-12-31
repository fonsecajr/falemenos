# Frases salvas no Shiu

## Referência e implementação

O [Comilla](https://github.com/IgnacioNavarro/comilla/tree/d5ce7b07176107d733e06524364454d8e936ef95) oferece duas opções diferentes. O [guia](https://github.com/IgnacioNavarro/comilla/blob/d5ce7b07176107d733e06524364454d8e936ef95/docs/guide.md) descreve uma lista de frases completas para mensagens recorrentes e um vocabulário de nomes e termos para o ditado livre. O aplicativo distribuído reconhece inglês. O [modelo espanhol](https://github.com/IgnacioNavarro/comilla/blob/d5ce7b07176107d733e06524364454d8e936ef95/docs/models.md) é experimental. O Shiu implementa ambas as opções com seu VSR-PT local.

No [modo de favoritas](../README.md#personalizar-o-ditado-em-português), o Shiu compara a sequência visual com a lista após uma pausa ou ao soltar a tecla. Por exemplo, “Consigo ir na segunda.” e “Não consigo ir na segunda.” têm consequências opostas. Se a leitura for ambígua, o app indica “Leitura incerta” e descarta o ditado inteiro. Ainda é possível escolher a frase errada.

O [motor do Comilla](https://github.com/IgnacioNavarro/comilla/blob/d5ce7b07176107d733e06524364454d8e936ef95/Engine/Beam.h) compara cada sequência de símbolos com a evidência visual do trecho completo. Uma candidata precisa ter apoio suficiente e vantagem sobre a segunda. Isso permite avaliar uma frase mesmo quando ela ficou fora das alternativas do ditado livre. O [relatório dos autores](https://github.com/IgnacioNavarro/comilla/blob/d5ce7b07176107d733e06524364454d8e936ef95/docs/evaluation.md) registra quatro aceitações falsas em 88 tentativas com a resposta removida da lista. Esse resultado é dos testes deles em outros idiomas.

## Experimento local

O [motor em português](../Engine/dictation_pt.py) soma os alinhamentos possíveis com CTC e compara o custo de cada frase com o melhor caminho quadro a quadro. O desconto por comprimento se limita a quatro símbolos para reduzir a diluição de uma negação curta. A melhor opção precisa atingir um limite de custo e se destacar da segunda. Gravações com menos de oito ou mais de 300 quadros a 25 fps ficam de fora. Os limites ainda são experimentais.

No ditado livre, o vocabulário só favorece uma alternativa próxima que altere uma palavra, contenha mais termos completos da lista e preserve as palavras protegidas. O filtro opcional usa o escore médio do decodificador, a distância até alternativas e uma margem maior para diferenças em termos protegidos. Os escores não representam probabilidades calibradas de acerto.

O [diagnóstico](../script/check_phrases_pt.py) usa a mesma seleção de favoritas, com as 66 frases públicas de prática em vez das listas pessoais.

Com o pacote em `.build/vsr-pt`, execute na raiz do projeto

```sh
"$HOME/Library/Application Support/FaleMenos/Runtime/bin/python3" -B script/check_phrases_pt.py
```

| Verificação | Resultado local |
| --- | --- |
| Frases de prática representáveis por sequências distintas no vocabulário | 66 de 66 |
| Seleção com evidência sintética ideal gerada a partir da resposta | 66 de 66 |
| Aceitações indevidas ao excluir a resposta dessa mesma simulação | 0 de 66 |
| Trechos uniformes de 25, 50 e 100 quadros rejeitados com os pesos reais | 3 de 3 |

Os sinais sintéticos já contêm a sequência correta. Esses números verificam a implementação e não estimam a precisão com pessoas. Os quadros uniformes só testam a ausência de informação visual. O diagnóstico não acessa a câmera.

## Como avaliar com pessoas

1. Escolher uma lista antes de iniciar a sessão. Incluir pares com negação, números e datas. Manter a lista independente das seis frases de **Medir precisão**.
2. Usar um conjunto de tomadas para escolher os limites e outro para avaliar. Separar fala silenciosa de fala em voz baixa. Incluir pausas, movimentos sem fala e frases que não estão na lista.
3. Contar acertos, rejeições, trocas e aceitações fora da lista. Repetir retirando a resposta certa. Destacar inversões de sentido e medir o tempo após a última palavra.
4. Usar um campo de texto de teste sem envio automático. Confirmar a grafia, a pontuação e a ausência de escrita quando a leitura for recusada.
