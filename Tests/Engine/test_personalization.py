from pathlib import Path
import sys
import unittest
from unittest.mock import patch, Mock

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "Engine"))
import context_pt
import live


class PersonalizationTests(unittest.TestCase):
    def test_only_assessments_receive_alternatives_and_reset_clears_the_flag(self):
        engine = live.Engine.__new__(live.Engine)
        engine.is_vsr = True
        engine.model_name = "VSR-PT"
        engine.pending = set()
        engine.previews = live.Queue()
        engine.phrases = live.Queue()
        engine.encode = Mock(return_value=1)
        engine.model = Mock()

        def decode(enc, cancelled, beam, alternatives):
            alternatives.extend([("a casa", .4), ("a casa", .5), ("a caixa", .6)])
            return "a caixa"

        engine.model.decode = decode
        for assessment in (True, False):
            engine.reset(assessment=True) if assessment else engine.reset()
            engine.pending.add(7)
            job = (7, [(0., live.np.zeros(1))], "")
            with (patch.object(engine.phrases, "get", side_effect=[job, StopIteration]),
                  patch.object(live, "emit") as emit, self.assertRaises(StopIteration)):
                engine.final_worker()
            extra = {"alternatives": ["a casa"]} if assessment else {}
            emit.assert_called_once_with("final", id=7, text="a caixa", model="VSR-PT", **extra)

    def test_change_needs_a_similar_visual_alternative_and_local_evidence(self):
        self.assertEqual(context_pt.suggest("ao mesmo tembo", [("ao mesmo tempo", .3)]), "ao mesmo tempo")
        for candidate, gap in [("ao mesmo tempo", 1.6), ("ao mesmo", 0), ("ao mesmo dia", .01),
                               ("o mesmo tempo", .01), ("ao mesmo tenbo", .1)]:
            self.assertEqual(context_pt.suggest("ao mesmo tembo", [(candidate, gap)]), "ao mesmo tembo")

    def test_does_not_replace_protected_words(self):
        for old, new in [("três", "treze"), ("cinquenta", "cinco"), ("nada", "nunca"),
                         ("enviar", "envia"), ("sexta", "sesta"), ("2000", "2001")]:
            with patch.object(context_pt, "counts", return_value={"a " + new: 400}):
                self.assertEqual(context_pt.suggest("a " + old, [("a " + new, 0.)]), "a " + old)

    def test_final_retains_raw_words_and_proposes_a_separate_revision(self):
        engine = live.Engine.__new__(live.Engine)
        engine.is_vsr = True
        engine.model = Mock()
        def decode(enc, cancelled, beam, alternatives):
            alternatives.append(("ao mesmo tempo", .3))
            return "ao mesmo tembo"
        engine.model.decode = decode
        self.assertEqual(engine.final_text(1, lambda: False, 4), ("ao mesmo tembo", "ao mesmo tempo"))
        with patch.object(context_pt, "counts", side_effect=OSError), patch.object(live, "report_error"):
            self.assertEqual(engine.final_text(1, lambda: False, 4), ("ao mesmo tembo", None))

    def test_threshold_is_bounded_and_survives_reset(self):
        engine, tracker = Mock(), Mock()
        tracker.detect.return_value = live.np.ones((478, 2))
        cap = live.Capture(engine, tracker)
        with (patch.object(cap, "crop", return_value=[1., None]), patch.object(cap, "motion", return_value=.025),
              patch.object(live, "emit")):
            cap.frame(None, 1.)
            cap.frame(None, 1.04)
            self.assertFalse(cap.phrase)
            cap.set_threshold(20000)
            cap.set_threshold(0)
            cap.clear()
            cap.frame(None, 1.08)
            cap.frame(None, 1.12)
            self.assertTrue(cap.phrase)
            self.assertAlmostEqual(cap.threshold, .02)
