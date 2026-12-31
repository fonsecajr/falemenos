# Credits and model terms

## Included material

| Material | Origin | Notice in this tree |
| --- | --- | --- |
| Face tracking, anchors, crops and the PyTorch FLARE port including the decoder dictionary | [Ghostwriter contributors, revision 9762f3b](https://github.com/at-src/ghostwriter-kw/tree/9762f3bbbc4115a8cab107250399f33b22aa16bf) | [MIT](Engine/LICENSE.Ghostwriter) |
| FLARE encoder components in the port | [Jing-Xuan Zhang and contributors](https://github.com/jxzhanggg/FLARE) | [MIT](Engine/flare/LICENSE.FLARE) |
| ConvNeXt portions in the FLARE encoder | [Meta Platforms, Inc. and affiliates](https://github.com/facebookresearch/ConvNeXt) | [MIT](Engine/flare/LICENSE.ConvNeXt) |
| Transformers portions adapted in the FLARE visual encoder | [Hugging Face Transformers](https://github.com/huggingface/transformers/tree/v4.42.4) including Qwen, Llama and Mistral | [Apache 2.0](Engine/flare/LICENSE.Transformers) and credits in the file header |

The port is in `Engine/flare/`. Related helpers are `Engine/flanchors.py`, `Engine/flcrops.py` and `Engine/flface.py`. The conformer header includes upstream attribution. Retain the applicable notices in source and binary distributions.

## Bundled reader

Speechless converts the [FLARE Large fine-tuned checkpoint](https://huggingface.co/Anony94/FLARE-checkpoints/tree/4274a85d71186eda7ac425e13e0de27596b3265a) from the revision marked MIT by its publisher. See [Zhang et al.](https://arxiv.org/abs/2610.19559) and the [MIT notice](Engine/flare/LICENSE.FLARE). The packaged FLARE directory contains the notice and a manifest with the original URL and SHA-256. The build script extracts the encoder and small decoder directly, converts them to FP16 and verifies them against [the pinned digests](script/flare.sha256).

The same weight files carried a CC BY-NC 4.0 tag for the eight months before 22 December 2026, and the paper states that LRS2 and AVYT-talking, about a third of its training hours, are licensed for non-commercial use and were also used for fine-tuning. Anyone distributing this reader commercially should confirm its terms with the FLARE authors.

## Experimental Portuguese VSR reader (local, noncommercial)

The optional VSR-PT pack uses the Portuguese mTEDx + VoxCeleb2 + AVSpeech checkpoint
and token dictionary by Jeong Hun Yeo, Minsu Kim, Shinji Watanabe and Yong Man Ro,
[Visual Speech Recognition for Languages with Limited Labeled Data Using Automatic Labels from Whisper](https://github.com/JeongHun0716/vsr-low/tree/0114f5f1248a55507c551ed88a69bb978ec9f126)
(ICASSP 2024). The project publishes [CC BY-NC 4.0](https://github.com/JeongHun0716/vsr-low/blob/0114f5f1248a55507c551ed88a69bb978ec9f126/LICENSE).
Treat these assets as noncommercial. The local pack retains the notice in LICENSE.
The fork converts the checkpoint to FP32 safetensors, aligns the lips with MediaPipe,
and runs its own incremental decoder with smaller beams. The original weights and dictionary
are downloaded separately. The source URL and checksum are in the pack manifest.

## Portuguese context model

`Engine/context_pt.json.gz` contains aggregated counts of pairs and triples of words
from [Common Voice Portuguese Sentence Collector](https://github.com/common-voice/common-voice/blob/5a4c810093f785121d45fe2f6c6b034042a1b1b4/server/data/pt/sentence-collector.txt).
See the [Common Voice sentence licensing notice](https://github.com/common-voice/common-voice#licensing-and-content-source)
(CC0). `script/build_context_pt.py` pins the source and regenerates the counts.
This is separate from the visual checkpoint. Pilot video clips and training outputs are not bundled.

## Portuguese FLARE reader pack

This fork can bundle a reader for Brazilian Portuguese in place of the English one. Its visual encoder starts from the FLARE Large weights above. Its small decoder and its dictionary come from training that this fork runs with `script/train_portuguese.py`, on data chosen by whoever runs it. `script/pack_portuguese.py` copies the FLARE notice into the pack as `LICENSE`. Whoever trains a reader adds the terms of its training data beside them. See [docs/modelo-pt-BR.md](docs/modelo-pt-BR.md).

## Other bundled components

The direct download includes a signed Python environment. See Runtime/Notices and the individual package licences. In the bundled MediaPipe drawing utility, Speechless defers the plotting import until a plot is requested to avoid generating a font cache at startup.

| Component | Source and terms |
| --- | --- |
| Face tracking | [Google MediaPipe Face Landmarker](https://ai.google.dev/edge/mediapipe/solutions/vision/face_landmarker), [face mesh model card](https://storage.googleapis.com/mediapipe-assets/Model%20Card%20MediaPipe%20Face%20Mesh%20V2.pdf) and [task bundle](https://storage.googleapis.com/mediapipe-models/face_landmarker/face_landmarker/float16/1/face_landmarker.task) |
| English punctuation and capitalisation | [1-800-BAD-CODE English punctuation and truecasing](https://huggingface.co/1-800-BAD-CODE/punctuation_fullstop_truecase_english/tree/b26fd1c40e88678859048898218ea4edcc24c84a), Apache 2.0 |
| Portuguese punctuation and capitalisation, in the Portuguese reader pack only | [1-800-BAD-CODE Romance punctuation and truecasing](https://huggingface.co/1-800-BAD-CODE/punctuation_fullstop_truecase_romance/tree/1e8d395731a9e19471cee4b636f034e0cff7b405), Apache 2.0, covering Portuguese |

The [Apache 2.0 text](Engine/flare/LICENSE.Transformers) is included with the app. The task bundle, tokenizer and punctuation weights are supplied unchanged. Their versioned sources and SHA-256 digests are in the conversion script and digest list.
