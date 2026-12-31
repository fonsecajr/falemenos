from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "script"))
from language_pt import LanguageModel


class LanguageTests(unittest.TestCase):
    def test_model_only_selects_a_visual_candidate(self):
        model = LanguageModel(["Ao mesmo tempo."] * 10)
        self.assertEqual(model.choose("ao mesmo tembo", []), "ao mesmo tembo")
        self.assertEqual(model.choose("ao mesmo tembo", [("ao mesmo tempo", .1)]), "ao mesmo tempo")
        self.assertEqual(model.choose("ao mesmo tembo", [("ao mesmo tempo", 1.5)]), "ao mesmo tembo")

    def test_do_not_remove_negations_or_numbers(self):
        model = LanguageModel(["vou entrar"] * 10)
        for phrase in ("não vou entrar", "vou entrar 2", "vou entrar amanhã"):
            self.assertEqual(model.choose(phrase, [("vou entrar", .0)]), phrase)
