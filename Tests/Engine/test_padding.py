from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "Engine"))
try:
    import torch
    import torch.nn as nn
except ModuleNotFoundError:
    torch = None


@unittest.skipIf(torch is None, "FLARE requires PyTorch")
class PaddingTests(unittest.TestCase):
    """Training pads a batch. Padded positions must not reach any valid one."""

    def test_padded_decoder_batch_matches_single_clips(self):
        from flare.small_decoder import EOS, PAD, SmallDecoder

        torch.manual_seed(0)
        decoder = SmallDecoder(vocab=40, dim=32, ffn=48, heads=4, layers=2).eval()
        enc_a, enc_b = torch.randn(1, 7, 32), torch.randn(1, 11, 32)
        enc_pad = torch.zeros(2, 11, dtype=torch.bool)
        enc_pad[0, 7:] = True
        enc = torch.cat([nn.functional.pad(enc_a, (0, 0, 0, 4)), enc_b])
        tokens = torch.tensor([[EOS, 5, 6, PAD], [EOS, 8, 9, 10]])
        pad = tokens.eq(PAD)
        with torch.inference_mode():
            batch = decoder(tokens, enc, pad, enc_pad)
            alone_a = decoder(tokens[:1, :3], enc_a)
            alone_b = decoder(tokens[1:], enc_b)
        torch.testing.assert_close(batch[0, :2], alone_a[0, :2])
        torch.testing.assert_close(batch[1], alone_b[0])
        self.assertFalse(torch.isnan(batch).any())

    def test_masks_are_optional_and_default_to_the_inference_path(self):
        from flare.small_decoder import EOS, SmallDecoder

        torch.manual_seed(1)
        decoder = SmallDecoder(vocab=24, dim=16, ffn=24, heads=2, layers=1).eval()
        tokens, enc = torch.tensor([[EOS, 4, 5]]), torch.randn(1, 6, 16)
        with torch.inference_mode():
            torch.testing.assert_close(decoder(tokens, enc), decoder(tokens, enc, None, None), rtol=0, atol=0)

    def test_encoder_forwards_its_padding_mask_and_otherwise_pads_nothing(self):
        from flare.encoder import EMBED_DIM, FlareEncoder

        class Front(nn.Module):
            def __init__(self):
                super().__init__()
                self.proj = nn.Linear(88, EMBED_DIM)

            def forward(self, x):  # B×1×T×88×88 -> B×768×T
                return self.proj(x[:, 0].mean(-1)).transpose(1, 2)

        encoder = FlareEncoder.__new__(FlareEncoder)
        nn.Module.__init__(encoder)
        encoder.feature_extractor_video_face = Front()
        encoder.feature_extractor_video_lip = Front()
        encoder.layer_norm = nn.LayerNorm(EMBED_DIM * 3)
        encoder.post_extract_proj = nn.Linear(EMBED_DIM * 3, EMBED_DIM)
        masks = []
        encoder.encoder = lambda x, padding_mask: (masks.append(padding_mask.clone()), (x,))[1]
        frames = torch.zeros(1, 1, 5, 88, 88)
        encoder(frames, frames)
        self.assertEqual(masks[-1].shape, (1, 5))
        self.assertEqual(masks[-1].dtype, torch.bool)
        self.assertFalse(masks[-1].any())
        mask = torch.zeros(1, 5, dtype=torch.bool)
        mask[0, 3:] = True
        encoder(frames, None, mask)
        self.assertTrue(torch.equal(masks[-1], mask))
        with torch.inference_mode():
            padded = encoder(frames, frames, mask)
        self.assertEqual(padded.shape, (1, 5, EMBED_DIM))


if __name__ == "__main__":
    unittest.main()
