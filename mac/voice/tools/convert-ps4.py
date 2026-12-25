#!/usr/bin/env python3
"""Turns PS4 (https://huggingface.co/TaurenMountain/PS4, Apache-2.0) into the two Core ML models of the voice. Nobody needs this to set Understudy up:
mac/setup.sh downloads the result. A Linux machine with 16 GB of memory is enough, a graphics card isn't needed.

    pip install numpy torch==2.11.0 coremltools==9.0 huggingface_hub soundfile
    python3 convert-ps4.py out          # writes out/PS4Voice.mlpackage and out/PS4Separator4s.mlpackage
    xcrun coremlc compile out/PS4Voice.mlpackage out && xcrun coremlc compile out/PS4Separator4s.mlpackage out      # on a Mac

The weights stay the same, as 16-bit numbers. What changes is the form: sizes are fixed (four seconds of sound at 16 kHz), and the Fourier transforms stay
outside, in OneVoice.swift."""
import pathlib
import sys

import coremltools as ct
import numpy as np
import torch
import torch.nn as nn
from huggingface_hub import hf_hub_download

REVISION = "8feb7a1b3da1264659f155c42bfb40a5be88d730"
FRAMES = 501  # four seconds
OUT = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "out")
OUT.mkdir(parents=True, exist_ok=True)

# Their own code for the model, from the same place and the same version as the weights.
sys.path.insert(0, str(pathlib.Path(hf_hub_download("TaurenMountain/PS4", "inference.py", revision=REVISION)).parent))
import inference as ps4  # noqa: E402

cpu = torch.device("cpu")
model = ps4.load_checkpoint(hf_hub_download("TaurenMountain/PS4", "checkpoint_epoch037.pt", revision=REVISION), ps4.build_model(cpu), cpu).eval()


class Voice(nn.Module):
    """What a voice sounds like, from its filter banks."""

    def __init__(self):
        super().__init__()
        self.m = model.spk_model

    def forward(self, fbank):
        return self.m(fbank)[-1]


class Rnn(nn.Module):
    """Their ResRNN, with fixed sizes."""

    def __init__(self, rnn):
        super().__init__()
        self.r = rnn

    def forward(self, x):
        y, _ = self.r.rnn(self.r.norm(x).transpose(1, 2))
        return x + self.r.proj(y).transpose(1, 2)


class Pull(nn.Module):
    """One voice out of the mix, as spectra: real and imaginary parts as two channels."""

    def __init__(self, frames):
        super().__init__()
        self.m, self.T, self.widths, self.N, self.f = model, frames, model.band_width, model.nband, model.feature_dim
        blocks = model.separator.separation[1:]
        self.along = nn.ModuleList(Rnn(b.band_rnn) for b in blocks)
        self.across = nn.ModuleList(Rnn(b.band_comm) for b in blocks)

    def forward(self, spec, voice):
        T, N, f = self.T, self.N, self.f
        at, parts, feats = 0, [], []
        for w, bn in zip(self.widths, self.m.BN):
            p = spec[:, :, at:at + w]
            parts.append(p)
            feats.append(bn(p.reshape(1, w * 2, T)))
            at += w
        x = torch.cat(feats, 0)  # bands, features, frames
        fuse = self.m.separator.separation[0]
        if hasattr(fuse.fc, "linear"):
            x = x * fuse.fc.linear(voice).reshape(1, f, 1)
        else:
            x = fuse(x[None], voice[:, None, :, None]).reshape(N, f, T)
        for a, c in zip(self.along, self.across):
            x = a(x)
            x = c(x.permute(2, 1, 0)).permute(2, 1, 0)
        out = []
        for i, w in enumerate(self.widths):
            o = self.m.mask[i](x[i:i + 1]).reshape(1, 2, 2, w, T)
            k, p = o[:, 0] * torch.sigmoid(o[:, 1]), parts[i]
            out.append(torch.stack([p[:, 0] * k[:, 0] - p[:, 1] * k[:, 1], p[:, 0] * k[:, 1] + p[:, 1] * k[:, 0]], 1))
        return torch.cat(out, 2)


window = torch.hann_window(512)


def fbank(own):
    e = (model.spk_encoder(model.preEmphasis(own[None])) + 1e-8).log()
    return (e - e.mean(-1, keepdim=True)).permute(0, 2, 1)


def spectrum(x):
    z = torch.stft(x[None], 512, 128, window=window, return_complex=True)
    return torch.stack([z.real, z.imag], 1)


def wave(s, n):
    return torch.istft(torch.complex(s[:, 0], s[:, 1]), 512, 128, window=window, length=n)[0]


# The rewritten model has to say the same as theirs. Any sound shows that; this one is made up.
torch.manual_seed(1)
t = torch.arange(160000) / 16000
own = sum(torch.sin(2 * torch.pi * 140 * n * t) / n for n in range(1, 20)) * (0.5 + 0.5 * torch.sin(2 * torch.pi * 3 * t)) * 0.1
mix = own[:64000] + 0.05 * torch.randn(64000)
voice, pull = Voice().eval(), Pull(FRAMES).eval()
with torch.no_grad():
    bank, spec = fbank(own), spectrum(mix)
    v = voice(bank)
    got, want = wave(pull(spec, v), 64000), model(mix[None], own[None])[0][0]
    off = float((got - want).abs().max() / want.abs().max())
    print("largest difference between the rewritten model and theirs, as part of the loudest sample:", off)
    if off > 1e-3:
        sys.exit("The rewritten model says something else than theirs.")
    traced_voice, traced_pull = torch.jit.trace(voice, bank[:, :800]), torch.jit.trace(pull, (spec, v))

half = np.float16
how = dict(convert_to="mlprogram", minimum_deployment_target=ct.target.macOS15, compute_units=ct.ComputeUnit.CPU_ONLY, compute_precision=ct.precision.FLOAT16)
ct.convert(traced_voice, inputs=[ct.TensorType("fbank", (1, ct.RangeDim(63, 2001, default=1251), 80), dtype=half)],
           outputs=[ct.TensorType("speaker_embedding", dtype=half)], **how).save(str(OUT / "PS4Voice.mlpackage"))
ct.convert(traced_pull, inputs=[ct.TensorType("spectrum_ri", spec.shape, dtype=half), ct.TensorType("speaker_embedding", (1, 192), dtype=half)],
           outputs=[ct.TensorType("estimated_spectrum_ri", dtype=half)], **how).save(str(OUT / "PS4Separator4s.mlpackage"))
print("Written to", OUT)
