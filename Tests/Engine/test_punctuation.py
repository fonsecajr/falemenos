import os
from pathlib import Path
from queue import Queue
import sys
from tempfile import TemporaryDirectory
from threading import Event, current_thread
import unittest
from unittest.mock import Mock, call, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "Engine"))
from punctuation import Punctuator, PunctuationWorker, safe_result


class PunctuationTests(unittest.TestCase):
    def test_only_sentence_marks_and_case_can_change(self):
        self.assertEqual(safe_result("yes i’m here can you see me", "Yes, I'm here. Can you see me?"),
                         "Yes, I’m here. Can you see me?")
        self.assertEqual(safe_result("is iOS 19 on my iPhone", "Is ios 19 on my iphone?"),
                         "Is iOS 19 on my iPhone?")
        self.assertEqual(safe_result("keep 03a", "Keep 03A."), "Keep 03a.")

    def test_reject_changed_words_numbers_boundaries_and_punctuation(self):
        for source, candidate in [
            ("i can't", "I can."), ("i can", "I can't."), ("he'll call", "Hell call."),
            ("it’s here", "Its here."), ("go left", "Go right."), ("go now", "Now go."),
            ("we need 5", "We need 50."), ("5", "5.0"), ("go now", "Go."),
            ("here", "Over here."), ("thanks", "Thanks..."), ("5.25", "525."),
            ("email @example", "Email example."), ("go  now", "Go now."),
        ]:
            with self.subTest(source=source, candidate=candidate):
                self.assertEqual(safe_result(source, candidate), source)

    def test_accented_words_are_formatted_but_never_respelled(self):
        self.assertEqual(safe_result("você pode vir hoje", "Você pode vir, hoje?"), "Você pode vir, hoje?")
        self.assertEqual(safe_result("isso é ação da empresa", "Isso é ação da empresa."),
                         "Isso é ação da empresa.")
        for source, candidate in [
            ("o cafe esta pronto", "O café está pronto."), ("o pao", "O pão."),
            ("e ai", "É aí?"), ("nao vou", "Não vou."), ("avó", "Avô."),
            ("rua ã", "Rua A."), ("sim", "¡Sí."), ("meu e-mail", "Meu e-mail."),
        ]:
            with self.subTest(source=source, candidate=candidate):
                self.assertEqual(safe_result(source, candidate), source)

    def test_accented_text_reaches_the_model_in_nfc(self):
        import numpy as np

        formatter = Punctuator.__new__(Punctuator)
        formatter.tokenizer = Mock()
        formatter.tokenizer.encode.return_value = [1, 5, 6, 2]
        formatter.tokenizer.id_to_piece.side_effect = ["▁olá", "▁mundo"]
        formatter.model = Mock()
        marks, caps = np.zeros((1, 4), dtype=np.int64), np.zeros((1, 4, 16), dtype=bool)
        marks[0, 2], caps[0, 1, 1] = 2, True
        formatter.model.run.return_value = (None, marks, caps, None)
        self.assertEqual(formatter.format("ola\u0301 mundo"), "Olá mundo.")
        formatter.tokenizer.encode.assert_called_once_with("olá mundo", add_bos=True, add_eos=True)
        for source in ("meu e-mail", "ação!\nfim", "x" * 4097):
            self.assertEqual(formatter.format(source), source)
        self.assertEqual(formatter.model.run.call_count, 1)

    def test_worker_loads_only_the_files_its_language_pack_names(self):
        with TemporaryDirectory() as root, patch("punctuation.Punctuator") as load:
            for name in ("english.model", "english.onnx"):
                (Path(root) / name).touch()
            emit = Mock()
            worker = PunctuationWorker(emit, folder=Path(root), files=("pt.model", "pt.onnx"))
            worker.warm()
            worker.request(1, "olá")
            worker.close()
            load.assert_not_called()
            emit.assert_called_once_with("formatted", id=1, text="olá")
            worker = PunctuationWorker(emit, folder=Path(root), files=())
            worker.request(2, "olá de novo")
            worker.close()
            load.assert_not_called()
            self.assertEqual(emit.call_args, call("formatted", id=2, text="olá de novo"))
        formatter = Punctuator.__new__(Punctuator)
        formatter.tokenizer = Mock()
        formatter.tokenizer.encode.return_value = list(range(257))
        formatter.model = Mock()
        for source in ("", "hi!\nthere", "it costs £5.20", "user@example.org",
                       "can't  wait", "x" * 4097, "word " * 254 + "word"):
            self.assertEqual(formatter.format(source), source)
        formatter.tokenizer.encode.assert_called_once()
        formatter.model.run.assert_not_called()

    def test_missing_files_return_raw_even_when_warm(self):
        with TemporaryDirectory() as root, patch("punctuation.Punctuator") as load:
            emit = Mock()
            worker = PunctuationWorker(emit, warm=True, folder=Path(root))
            worker.request(45, "i’m here")
            worker.close()
            load.assert_not_called()
            emit.assert_called_once_with("formatted", id=45, text="i’m here")

    def test_lazy_load_ordered_unload_reload_and_error_recovery(self):
        replies = Queue()
        started, release = Event(), Event()

        def format_text(text):
            if text == "slow":
                started.set()
                release.wait(2)
            if text == "fail":
                raise ValueError("inference error")
            return text.capitalize() + "."

        def emit(kind, id, text):
            replies.put((kind, id, text, current_thread()))

        with TemporaryDirectory() as root, patch("punctuation.Punctuator") as load:
            for name in ("english.model", "english.onnx"):
                (Path(root) / name).touch()
            load.return_value.format.side_effect = format_text
            worker = PunctuationWorker(emit, folder=Path(root))
            load.assert_not_called()
            worker.request(1, "slow")
            self.assertTrue(started.wait(1))
            worker.request(2, "fail")
            worker.unload()
            worker.request(3, "again")
            self.assertTrue(replies.empty())
            release.set()
            worker.close()
            self.assertEqual(load.call_count, 2)
            for key, text in enumerate(["Slow.", "fail", "Again."], 1):
                self.assertEqual(replies.get_nowait(), ("formatted", key, text, worker.thread))
            self.assertTrue(replies.empty())

    def test_warm_failure_is_silent_and_retried(self):
        with TemporaryDirectory() as root, patch("punctuation.Punctuator") as load:
            for name in ("english.model", "english.onnx"):
                (Path(root) / name).touch()
            model = Mock()
            model.format.return_value = "Hi."
            load.side_effect = [RuntimeError("load failed"), model]
            emit = Mock()
            worker = PunctuationWorker(emit, warm=True, folder=Path(root))
            worker.request(1, "hi")
            worker.close()
            emit.assert_called_once_with("formatted", id=1, text="Hi.")

    def test_reenabling_prewarms_one_model_for_all_caption_revisions(self):
        with TemporaryDirectory() as root, patch("punctuation.Punctuator") as load:
            for name in ("english.model", "english.onnx"):
                (Path(root) / name).touch()
            emit = Mock()
            worker = PunctuationWorker(emit, warm=True, folder=Path(root))
            worker.unload()
            worker.warm()
            worker.request(1, "can we")
            worker.request(2, "can we go")
            worker.close()
            self.assertEqual(load.call_count, 2)
            self.assertEqual([args[0][0] for args in load.return_value.format.call_args_list],
                             ["hello", "hello", "can we", "can we go"])
            self.assertEqual(emit.call_count, 2)

    @unittest.skipUnless(os.getenv("TEST_PUNCTUATION_DIR"), "Supply a local English model folder")
    def test_local_english_model(self):
        model = Punctuator(Path(os.environ["TEST_PUNCTUATION_DIR"]))
        self.assertEqual(model.format("can we try that one more time"), "Can we try that one more time?")
        self.assertEqual(model.format("i don't have 50 pounds"), "I don't have 50 pounds.")
        self.assertEqual(model.format("can you come over i’m leaving now"), "Can you come over? I’m leaving now.")
