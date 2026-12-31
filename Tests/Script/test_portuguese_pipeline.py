"""Exercise the Portuguese reader pipeline on synthetic video.

    python -B -m unittest discover -s Tests/Script

The fast tests cover data preparation, the vocabulary and the pack. Set
TEST_PUNCTUATION_DIR to a folder with sp.model and model.onnx of the pinned
Romance model to assemble a real pack, and TEST_TRAINING=1 to also run the
training recipe once on random encoder weights, which needs about 2 GB.
"""
from pathlib import Path
import json
import os
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "script"))
sys.path.insert(0, str(ROOT / "Engine"))

import cv2
import numpy as np

import prepare_portuguese as preparing
import pack_portuguese
from flanchors import LEFT_EYE, LIPS, NOSE_BASE, RIGHT_EYE
from flcrops import CropParams

REF = [[102.074, 94.272], [156.361, 93.578], [129.004, 135.903], [129.313, 157.823]]
PREPROCESS = {"fps": 25, "size": 96, "reference_canvas": 256, "smoothing_window": 12,
              "lip_reference": REF, "face_reference": REF, "face_canvas": 256,
              "input_crop": 88, "image_mean": 0.421, "image_std": 0.165, "gray": True}
LINES = [
    ("c01", "Bom dia, pessoal.", "ana"), ("c02", "Pode mudar a reunião para sexta?", "ana"),
    ("c03", "Ponha o mapa no correio, por favor.", "bruno"), ("c04", "Podemos reservar uma sala maior.", "bruno"),
    ("c05", "Falta o botão na parte de baixo.", "carla"), ("c06", "Guarde uma cópia antes de começar.", "carla"),
    ("c07", "As duas fotos ficaram tremidas.", "diego"), ("c08", "O orçamento melhorou bastante.", "diego"),
    ("c09", "A gente pode se atrasar um pouco.", "elisa"), ("c10", "Eu volto num instante.", "elisa"),
]


def video(path: Path, seconds: float, seed: int) -> None:
    writer = cv2.VideoWriter(str(path), cv2.VideoWriter_fourcc(*"mp4v"), 30, (320, 240))
    assert writer.isOpened(), "This OpenCV build cannot write mp4"
    rng = np.random.default_rng(seed)
    for index in range(round(seconds * 30)):
        frame = rng.integers(0, 40, (240, 320, 3), dtype=np.uint8)
        x = 100 + int(60 * np.sin(index / 4))  # A bright block moving where a mouth would be
        cv2.rectangle(frame, (x, 160), (x + 60, 190), (230, 230, 230), -1)
        writer.write(frame)
    writer.release()


def face(frame, t_ms):
    """Landmarks of a frontal face: every group of the mesh sits on one point."""
    height, width = frame.shape[:2]
    marks = np.zeros((478, 2), np.float32)
    for indices, (x, y) in ((RIGHT_EYE, (.38, .42)), (LEFT_EYE, (.62, .42)),
                            (NOSE_BASE, (.5, .55)), (LIPS, (.5, .71))):
        marks[indices] = (x * width, y * height + 2 * np.sin(t_ms / 90))
    return marks


def script(name: str, *arguments: str | Path) -> str:
    """Run one project script and return everything it printed, or fail with it."""
    result = subprocess.run([sys.executable, "-B", str(ROOT / "script" / name), *map(str, arguments)],
                            capture_output=True, text=True)
    if result.returncode:
        raise AssertionError(f"{name} failed:\n{result.stdout}\n{result.stderr}")
    return result.stdout + result.stderr


class PortuguesePipelineTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(TemporaryDirectory()))
        self.params = CropParams.from_dict(PREPROCESS)
        self.rows = [dict(id=uid, text=preparing.normalise(text), speaker=speaker,
                          video=self.root / f"{uid}.mp4", start=0, end=None)
                     for uid, text, speaker in LINES]
        for index, row in enumerate(self.rows):
            video(row["video"], 2.4 + index * .1, index)

    def clips(self, path: Path) -> int:
        capture = cv2.VideoCapture(str(path))
        count = int(capture.get(cv2.CAP_PROP_FRAME_COUNT))
        width, height = capture.get(cv2.CAP_PROP_FRAME_WIDTH), capture.get(cv2.CAP_PROP_FRAME_HEIGHT)
        capture.release()
        self.assertEqual((width, height), (96., 96.))
        return count

    def test_preparation_crops_at_25_fps_and_skips_unusable_clips(self):
        short = dict(id="curto", text="oi", speaker="ana", video=self.root / "curto.mp4", start=0, end=None)
        video(short["video"], .2, 99)
        for name in ("lip", "face"):
            (self.root / name).mkdir()
        kept, skipped = preparing.prepare(self.rows + [short], self.root, face, self.params)
        self.assertEqual(len(kept), len(LINES))
        self.assertEqual(skipped, {"shorter than half a second": 1})
        # 2.4 s at 30 fps resamples to 60 periods of 40 ms.
        self.assertEqual(kept[0][1], 60)
        frames = preparing.segment(self.rows[0]["video"], 0, None)
        lips, _, reason = preparing.crops(frames, face, self.params, vsr_crop=True)
        self.assertIsNone(reason)
        self.assertEqual(lips.shape, (60, 96, 96))
        for row, frames in kept:
            self.assertEqual(self.clips(self.root / "lip" / f"{row['id']}.mp4"), frames)
            self.assertEqual(self.clips(self.root / "face" / f"{row['id']}.mp4"), frames)
        _, unfound = preparing.prepare(self.rows[:2], self.root, lambda frame, t_ms: None, self.params)
        self.assertEqual(unfound, {"without a steady face": 2})
        # A face lost for a few frames is bridged. Lost for long, the clip goes.
        def flickering(frame, t_ms):
            return None if 880 <= t_ms < 1040 else face(frame, t_ms)
        kept, skipped = preparing.prepare(self.rows[:1], self.root, flickering, self.params)
        self.assertEqual((len(kept), dict(skipped)), (1, {}))
        def lost(frame, t_ms):
            return None if 800 <= t_ms < 1600 else face(frame, t_ms)
        kept, skipped = preparing.prepare(self.rows[:1], self.root, lost, self.params)
        self.assertEqual((len(kept), dict(skipped)), (0, {"without a steady face": 1}))

    def test_splits_keep_speakers_apart_and_files_describe_the_clips(self):
        train, valid = preparing.split(self.rows, .4, seed=1)
        self.assertEqual(len(train) + len(valid), len(LINES))
        self.assertTrue({row["speaker"] for row in train}.isdisjoint({row["speaker"] for row in valid}))
        self.assertGreaterEqual(len(valid), 4)
        preparing.save(self.root, "train", [(row, 60) for row in train])
        rows = (self.root / "train.tsv").read_text().splitlines()
        self.assertEqual(rows[0], ".")
        uid = train[0]["id"]
        self.assertEqual(rows[1], f"{uid}\tface/{uid}.mp4\tlip/{uid}.mp4\tnull\t60\t38400")
        self.assertEqual((self.root / "train.wrd").read_text().splitlines(), [row["text"] for row in train])
        manifest = self.root / "clips.jsonl"
        manifest.write_text("\n".join(json.dumps({"id": r["id"], "video": str(r["video"]), "text": r["text"] + "!"})
                                      for r in self.rows) + "\n")
        self.assertEqual([row["text"] for row in preparing.read_manifest(manifest)], [r["text"] for r in self.rows])
        manifest.write_text(manifest.read_text() + json.dumps({"id": "x/../y", "video": "v", "text": "oi"}) + "\n")
        with self.assertRaises(SystemExit):
            preparing.read_manifest(manifest)

    def test_vocabulary_covers_accents_and_fills_a_multiple_of_eight(self):
        texts = self.root / "train.wrd"
        texts.write_text("\n".join(row["text"] for row in self.rows * 40) + "\n")
        out = self.root / "spm"
        script("build_vocabulary.py", "--transcripts", texts, "--out", out, "--size", 60)
        from flare.small_decoder import load_symbols, detokenise
        import sentencepiece as sp
        symbols = load_symbols(out / "dict.wrd.txt")
        self.assertEqual((len(symbols), len(symbols) % 8), (64, 0))
        model = sp.SentencePieceProcessor(model_file=str(out / "spm.model"))
        sentence = "falta o botão na parte de baixo"
        encoded = model.encode(sentence, out_type=int)
        self.assertNotIn(model.unk_id(), encoded)
        pieces = [model.id_to_piece(i) for i in encoded]
        self.assertTrue(all(piece in symbols for piece in pieces))
        ids = [symbols.index(piece) for piece in pieces]
        self.assertEqual(detokenise(ids, symbols), sentence)
        self.assertIn("ç", {c for piece in symbols for c in piece})
        # "às" is not in the training text, so its first letter has no piece.
        self.assertIn(model.unk_id(), model.encode("às nove", out_type=int))
        heldout = self.root / "heldout.wrd"
        heldout.write_text("às nove e meia\n")
        report = script("build_vocabulary.py", "--transcripts", texts, "--heldout", heldout,
                        "--out", self.root / "spm2", "--size", 60)
        self.assertRegex(report, r"no piece spells à")

    @unittest.skipUnless(os.getenv("TEST_PUNCTUATION_DIR"), "Supply the pinned Romance model folder")
    def test_pack_assembles_verifies_and_rejects_damage(self):
        from safetensors.numpy import save_file
        run, english = self.root / "run", self.root / "english"
        run.mkdir()
        english.mkdir()
        english.joinpath("manifest.json").write_text(json.dumps(
            {"decoder": "small", "source": "test", "preprocess": PREPROCESS}))
        english.joinpath("landmarks.task").write_bytes(b"tracker")
        save_file({f"layer.{i}": np.zeros((1, 2), np.float16) for i in range(636)}, str(run / "encoder.safetensors"))
        save_file({**{f"layer.{i}": np.zeros((1, 2), np.float16) for i in range(158)},
                   "embed_tokens.weight": np.zeros((68, 4), np.float16)}, str(run / "decoder.safetensors"))
        run.joinpath("dict.wrd.txt").write_text("".join(f"▁p{i} 1\n" for i in range(64)))
        pack = self.root / "pack"
        script("pack_portuguese.py", "assemble", "--run", run, "--flare", english, "--out", pack,
               "--punctuation", os.environ["TEST_PUNCTUATION_DIR"])
        self.assertEqual(sorted(p.name for p in pack.iterdir()),
                         ["LICENSE", "LICENSE.Punctuation", "decoder.safetensors", "dict.wrd.txt", "encoder.safetensors",
                          "landmarks.task", "manifest.json", "model.onnx", "sp.model"])
        manifest = json.loads((pack / "manifest.json").read_text())
        self.assertEqual((manifest["language"], manifest["dictionary"], manifest["punctuation"]),
                         ("pt-BR", "dict.wrd.txt", ["sp.model", "model.onnx"]))
        self.assertEqual(manifest["preprocess"], PREPROCESS)
        digests = pack.with_suffix(".sha256")
        script("pack_portuguese.py", "verify", "--out", pack, "--digests", digests)
        (pack / "dict.wrd.txt").write_text("▁outra 1\n")
        with self.assertRaisesRegex(AssertionError, "Invalid asset: dict.wrd.txt"):
            script("pack_portuguese.py", "verify", "--out", pack, "--digests", digests)

    @unittest.skipUnless(os.getenv("TEST_TRAINING"), "Set TEST_TRAINING=1 to train once on random encoder weights")
    def test_training_recipe_reaches_a_pack_the_engine_loads(self):
        for name in ("lip", "face"):
            (self.root / "data" / name).mkdir(parents=True)
        data = self.root / "data"
        train, valid = preparing.split(self.rows, .4, seed=1)
        for name, part in (("train", train), ("valid", valid)):
            kept, _ = preparing.prepare(part, data, face, self.params)
            preparing.save(data, name, kept)
        spm = self.root / "spm"
        script("build_vocabulary.py", "--transcripts", data / "train.wrd", data / "valid.wrd",
               "--out", spm, "--size", 60)
        run, empty = self.root / "run", self.root / "empty"
        empty.mkdir()
        out = script("train_portuguese.py", "--data", data, "--spm", spm, "--flare", empty, "--out", run,
                     "--device", "cpu", "--steps", 4, "--warmup", 1, "--hold", 1, "--freeze", 4,
                     "--validate-every", 4, "--valid-clips", 4, "--max-frames", 130, "--threads", 2)
        self.assertIn("random weights", out)
        self.assertTrue((run / "decoder.safetensors").is_file())
        english = self.root / "english"
        english.mkdir()
        english.joinpath("manifest.json").write_text(json.dumps(
            {"decoder": "small", "source": "test", "preprocess": PREPROCESS}))
        english.joinpath("landmarks.task").write_bytes(b"tracker")
        pack = self.root / "pack"
        script("pack_portuguese.py", "assemble", "--run", run, "--flare", english, "--out", pack,
               "--punctuation", os.environ["TEST_PUNCTUATION_DIR"])
        import flare
        import live
        import torch
        from fast_beam import decode
        from punctuation import Punctuator
        reader = flare.load(pack, device="cpu")
        self.assertEqual(reader.language, "pt-BR")
        self.assertEqual(len(reader.symbols), 64)
        lip = np.stack(list(read_lip(data, train[0]["id"]))).astype(np.uint8)
        with torch.inference_mode():
            text = decode(reader, reader.encode(lip, lip), lambda: False, beam=4)
        self.assertIsInstance(text, str)
        with patch.object(live, "MODEL_DIR", pack):
            self.assertEqual(live.pack_settings(), ("pt-BR", ("sp.model", "model.onnx")))
        self.assertEqual(Punctuator(pack, ("sp.model", "model.onnx")).format("você pode vir"), "Você pode vir.")


def read_lip(data: Path, uid: str):
    capture = cv2.VideoCapture(str(data / "lip" / f"{uid}.mp4"))
    try:
        while True:
            ok, frame = capture.read()
            if not ok:
                return
            yield cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY)
    finally:
        capture.release()


if __name__ == "__main__":
    unittest.main()
