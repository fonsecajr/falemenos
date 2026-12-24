from io import BytesIO
import json
from pathlib import Path
import struct
import sys
import unittest
from unittest.mock import Mock, patch

import numpy as np
import torch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "Engine"))
import live
import personal_pt
import vsr_pt
from flcrops import aligned_mouth


class PersonalProfileTests(unittest.TestCase):
    def test_training_grid_and_border(self):
        marks = np.array([[10, 10], [50, 10], [30, 20], [30, 40]], np.float32)
        gray = np.tile(np.arange(100, 200, dtype=np.uint8), (100, 1))
        crop = aligned_mouth(gray, marks, marks + 80)
        self.assertEqual(crop.shape, (96, 96))
        self.assertEqual(crop[48, 48], 130)
        self.assertEqual(crop.min(), 100)
        for side in (76, 88, 96):
            self.assertEqual(vsr_pt.mouth_input(crop[None], side).shape, (1, 88, 88))
        np.testing.assert_array_equal(vsr_pt.mouth_input(crop[None])[0], crop[4:92, 4:92])

    def test_training_is_bounded_and_does_not_change_frozen_weights(self):
        reader = Mock()
        reader.symbols = ["<blank>", "<unk>", "▁", "▁a", "a", "▁ação", "<eos>"]
        self.assertEqual(personal_pt.tokenize("A ação!", reader.symbols), [3, 5])
        self.assertEqual(personal_pt.tokenize("erro", reader.symbols), [])
        head = reader.ctc.ctc_lo = torch.nn.Linear(768, len(reader.symbols))
        weights = head.weight.detach().clone()
        with torch.inference_mode():
            enc = torch.randn(1, 30, 768)
            delta = personal_pt.fit_take(reader, enc, "A ação.")
            self.assertIsNone(personal_pt.fit_take(reader, enc[:, :7], "A ação."))
            self.assertIsNone(personal_pt.fit_take(reader, enc, "???"))
        self.assertEqual(len(delta), 768)
        self.assertFalse(torch.equal(personal_pt.profile(delta), torch.ones(768)))
        self.assertIsNone(head.weight.grad)
        torch.testing.assert_close(head.weight, weights)

    def test_invalid_profiles_and_truncated_messages(self):
        self.assertIsNone(personal_pt.profile([]))
        for value in ([0], [1.] * 768, [float("nan")] * 768):
            with self.assertRaises(ValueError):
                personal_pt.profile(value)
        for data in (b"", struct.pack(">I", 32769), struct.pack(">I", 2) + b"["):
            with self.assertRaises(ValueError):
                live.read_personal_value(BytesIO(data))
        text = json.dumps("Uma ação").encode()
        self.assertEqual(live.read_personal_value(BytesIO(struct.pack(">I", len(text)) + text)), "Uma ação")

    def test_training_returns_only_numeric_update_and_reset_stops_training(self):
        engine = live.Engine.__new__(live.Engine)
        engine.is_vsr = True
        engine.model_name = "VSR-PT"
        engine.model = Mock()
        engine.pending = set()
        engine.previews = live.Queue()
        engine.phrases = live.Queue()
        engine.encode = Mock(return_value=torch.ones(1, 15, 768))
        engine.reset(prompt="Treino")
        engine.preview(1, [])
        self.assertTrue(engine.previews.empty())
        engine.pending.add(7)
        job = (7, [(0., np.zeros(1))], "")
        with (patch.object(engine.phrases, "get", side_effect=[job, StopIteration]),
              patch.object(personal_pt, "fit_take", return_value=[.03] * 768) as fit,
              patch.object(live, "emit") as emit, self.assertRaises(StopIteration)):
            engine.final_worker()
        fit.assert_called_once()
        engine.model.decode.assert_not_called()
        emit.assert_called_once_with("final", id=7, text="", model="VSR-PT", update=[.03] * 768)
        engine.reset(assessment=True)
        self.assertIsNone(engine.training_prompt)
        engine.reset()
        self.assertFalse(engine.assessment)
