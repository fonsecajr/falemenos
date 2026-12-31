"""Synthetic tests for personal dictionaries; no camera, account or network."""
from pathlib import Path
import sys
import unittest
from unittest.mock import Mock, patch
import torch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "Engine"))
from dictation_pt import Dictation, costs, select
import live

SYMBOLS = ["<blank>", "<unk>", "▁sim", "▁não", "▁vou", "<eos>"]


def config(favorites=(), vocabulary=(), strict=False):
    return {"favorites": list(favorites), "vocabulary": list(vocabulary), "strict": strict}


def signals(ids):
    rows = torch.full((len(ids), len(SYMBOLS)), -20.)
    rows[range(len(ids)), ids] = 0.
    return rows


class PersonalDictationTests(unittest.TestCase):
    def test_full_phrase_and_punctuation(self):
        hints = Dictation(config(["Vou.", "Não vou!"]), SYMBOLS)
        self.assertEqual(hints.match(signals([0, 3, 3, 0, 4, 0, 0, 0])), "Não vou!")
        self.assertEqual(hints.match(signals([0, 4, 4, 0, 0, 0, 0, 0])), "Vou.")
        self.assertEqual(hints.match(signals([0, 2, 0, 0, 0, 0, 0, 0])), "")
        self.assertEqual(hints.match(signals([0] * 25)), "")
        self.assertEqual(hints.match(signals([0, 4, 0])), "")
        self.assertEqual(hints.match(signals([4] * 301)), "")

    def test_no_winner_and_impossible_alignment(self):
        self.assertIsNone(select(torch.tensor([.1, .2])))
        self.assertIsNone(select(torch.tensor([3., 5.])))
        self.assertIsNone(select(torch.tensor([.1, torch.nan])))
        self.assertIsNone(select(costs(torch.zeros(20, 1003).log_softmax(-1), [[3]])))
        scores = costs(signals([2, 2]).log_softmax(-1), [[2, 2], [2]])
        self.assertEqual(select(scores), 1)
        self.assertTrue(scores[0].isinf())

    def test_vocabulary_never_synthesizes_or_changes_polarity(self):
        hints = Dictation(config(vocabulary=["Shiu", "São Paulo", "não"]), SYMBOLS)
        self.assertEqual(hints.refine("abra o xiu", [("abra o shiu", .3)]), "abra o shiu")
        self.assertEqual(hints.refine("abra o xiu", [("abra o shiu", .9)]), "abra o xiu")
        self.assertEqual(hints.refine("vou", [("não", .2)]), "vou")
        self.assertEqual(hints.refine("abra o xiu", []), "abra o xiu")
        self.assertFalse(hints.contains_term("paulo"))
        self.assertTrue(hints.contains_term("em são paulo"))

    def test_uncertainty(self):
        hints = Dictation(config(strict=True), SYMBOLS)
        self.assertEqual(hints.refine("vou", [("não vou", .6)]), "")
        self.assertEqual(hints.refine("casa", [("caixa", .1)]), "")
        self.assertEqual(hints.refine("casa", [("caixa", .45)]), "casa")

    def test_invalid_lists(self):
        for bad in [config(["sim", "Sim!"]), config(["3"]), config(["??"]), config(["foo"]),
                    config(["sim"], ["sim"]), config(["sim"] * 51)]:
            with self.assertRaises(ValueError):
                Dictation(bad, SYMBOLS)

    def test_favorites_isolated_from_training_assessment_and_normal_reset(self):
        engine = self.engine()
        engine.reset(config=config(["Sim."]))
        engine.model.ctc.ctc_lo.return_value = signals([0, 0, 2, 2, 0, 0, 0, 0])
        engine.preview(1, [])
        self.assertTrue(engine.previews.empty())
        self.assertEqual(engine.final_text(torch.zeros(1, 8, 768), lambda: False, 4), ("Sim.", None))
        engine.model.decode.assert_not_called()
        for kwargs in ({}, {"assessment": True}, {"prompt": "sim"}):
            engine.reset(config=config(["Sim."]))
            engine.reset(**kwargs)
            self.assertIsNone(engine.dictation)

    def engine(self):
        engine = live.Engine.__new__(live.Engine)
        engine.is_vsr = True
        engine.model_name = "VSR-PT"
        engine.pending = set()
        engine.previews = live.Queue()
        engine.phrases = live.Queue(maxsize=1)
        engine.model = Mock(symbols=SYMBOLS)
        return engine

    def test_guarded_rejection_never_uses_preview_or_partial(self):
        engine = self.engine()
        engine.reset(config=config(strict=True))
        engine.encode = Mock(return_value=1)
        def decode(*args, quality, **kwargs):
            quality.append(-6.)
            return "frase com pouca evidência"
        engine.model.decode = decode
        frames = [(i / 25, live.np.zeros(1)) for i in range(25)]
        for quick in (True, False):
            engine.text = "rascunho"
            with patch.object(live, "emit") as emit:
                engine.finish(7, frames, quick_final=quick)
                if not quick:
                    job = engine.phrases.get_nowait()
                    with patch.object(engine.phrases, "get", side_effect=[job, StopIteration]), self.assertRaises(StopIteration):
                        engine.final_worker()
                emit.assert_called_with("final", id=7, text="", model="VSR-PT", rejected=True)
