"""The algorithm tests need no downloads. Set TEST_VSR_PT_DIR for the pinned model."""
from itertools import product
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

import numpy as np
import torch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "Engine"))
import live
import vsr_pt as vsr


class PortugueseReaderTests(unittest.TestCase):
    def test_ctc_prefix_and_exact_scores_include_repeated_labels(self):
        probs = np.array([[.2, .5, .3], [.6, .1, .3], [.2, .3, .5], [.3, .4, .3]])
        exact = {}
        for path in product(range(3), repeat=len(probs)):
            text = tuple(x for t, x in enumerate(path) if x and (not t or x != path[t-1]))
            exact[text] = exact.get(text, 0.) + np.prod(probs[np.arange(len(probs)), path])
        state = np.full((2, len(probs), 1), -np.inf)
        state[0, :, 0] = np.cumsum(np.log(probs[:, 0]))
        paths = [()]
        for step in range(3):
            last = np.array([p[-1] if p else vsr.EOS for p in paths])
            ids = np.tile([1, 2], (len(paths), 1))
            scores, state = vsr.extend_ctc(np.log(probs), state, last, ids, step)
            paths = [p + (x,) for p in paths for x in (1, 2)]
            for i, path in enumerate(paths):
                expected = sum(v for k, v in exact.items() if k[:len(path)] == path)
                self.assertAlmostEqual(np.exp(scores.ravel()[i]), expected)
                self.assertAlmostEqual(np.exp(state[:, -1, i]).sum(), exact.get(path, 0.))

    def test_metal_compatible_frontend_matches_3d_convolution(self):
        with torch.inference_mode():
            frontend = vsr.Frontend().eval()
            x = torch.randn(7, 88, 88)
            ref = frontend.frontend3D(x[None, None])[0].transpose(0, 1)
            expected = frontend.trunk(ref).mean((-2, -1))
            torch.testing.assert_close(frontend(x)[0], expected, atol=1e-5, rtol=1e-4)

    def test_decoder_selection_and_cancellation(self):
        manifest = {"language": "pt", "decoder": "vsr-pt", "dictionary": "dict.wrd.txt",
                    "punctuation": ["sp.model", "model.onnx"],
                    "preprocess": {"lip_reference": [[1, 2]] * 4}}
        with (tempfile.TemporaryDirectory() as tmp, patch.object(live, "MODEL_DIR", Path(tmp)),
              patch.object(live, "launch"), patch.object(live, "emit") as emit,
              patch.object(torch.backends.mps, "is_available", return_value=False),
              patch.object(live.flare, "load") as flare, patch.object(vsr, "load") as load):
            path = Path(tmp) / "manifest.json"
            path.write_text(json.dumps(manifest))
            load.return_value.encode.return_value = torch.ones(1, 25, 768)
            load.return_value.decode.return_value = "você não"
            engine = live.Engine()
            self.assertEqual(engine.language, "pt")
            frames = [(t / 25, np.zeros((2, 96, 96), np.uint8)) for t in range(25)]
            engine.finish(1, frames, quick_final=True)
            emit.assert_called_with("final", id=1, text="você não", model="VSR-PT")
            self.assertEqual(engine.decode(torch.ones(1), lambda: True, 4), "")
            self.assertEqual(load.return_value.decode.call_count, 2)
            path.write_text(json.dumps({**manifest, "language": "en"}))
            with self.assertRaises(ValueError):
                live.Engine()
            flare.assert_not_called()

    @unittest.skipUnless(os.getenv("TEST_VSR_PT_DIR"), "Set TEST_VSR_PT_DIR to the local pack")
    def test_real_weights_vocabulary_and_punctuation(self):
        from punctuation import Punctuator
        folder = Path(os.environ["TEST_VSR_PT_DIR"])
        reader = vsr.load(folder)
        self.assertEqual(reader.symbols[595], "▁não")
        self.assertEqual(reader.symbols[985], "▁você")
        with torch.inference_mode():
            lips = np.full((18, 96, 96), 110, np.uint8)
            encoded = reader.encode(lips, None)
            self.assertEqual(tuple(encoded.shape), (1, 18, 768))
            self.assertTrue(torch.isfinite(encoded).all())
            self.assertIsInstance(reader.decode(encoded, lambda: False, 4), str)
        text = Punctuator(folder, ("sp.model", "model.onnx")).format("você não precisa fazer isso")
        self.assertEqual(text.rstrip(".?"), "Você não precisa fazer isso")
