"""Voice processing for recorded radio lines (tools/sfx/record_lines.py).

disguise(): shifts pitch and formants independently, so a recorded voice no longer sounds like the
person who recorded it (formants carry most of what makes a voice recognisable; pitch alone is
easy to undo). Uses ffmpeg's Rubber Band filter:
    1. asetrate x f + aresample: pitch AND formants up/down by f (and the tempo with them)
    2. atempo 1/f:               tempo back to normal (pitch and formants stay)
    3. rubberband pitch p/f, formant preserved: pitch to p, formants left at f
radio_preview(): the game's Radio bus (App.radio_bus) and RadioVoice furniture, approximated in
numpy/scipy, to hear a take as the game will play it. The game applies its own chain to the
clean (disguised) file; this is only for listening.
clean(): trims leading/trailing silence, removes DC, gentle high-pass, normalises.

All numbers are estimates chosen by ear.
"""
import os
import subprocess
import tempfile

import numpy as np
import scipy.signal as sg
import soundfile as sf

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SFX = os.path.join(ROOT, "assets", "sfx")

# Per station: pitch and formant shift in semitones (the recorder's starting values).
PRESETS = {
    "OPS": {"pitch": -3.0, "formant": -2.0},
    "SPARTAN 21": {"pitch": -4.5, "formant": -3.0},
    "INTEL": {"pitch": 2.0, "formant": 2.5},
    "R21": {"pitch": 1.5, "formant": 1.5},
}


def clean(x, sr, silence_db=-40.0, pad_s=0.08):
    """Mono float, DC removed, 80 Hz high-pass, silence trimmed, peak at -3 dBFS."""
    x = np.asarray(x, dtype=np.float64)
    if x.ndim > 1:
        x = x.mean(axis=1)
    x = x - x.mean()
    x = sg.sosfilt(sg.butter(2, 80.0, btype="high", fs=sr, output="sos"), x)
    hop = max(int(sr * 0.02), 1)
    env = np.array([np.sqrt(np.mean(x[i:i + hop] ** 2)) for i in range(0, max(len(x) - hop, 1), hop)])
    if env.size == 0 or env.max() <= 0:
        return x.astype(np.float32)
    db = 20 * np.log10(env / env.max() + 1e-9)
    on = np.where(db > silence_db)[0]
    if on.size:
        a = max(0, on[0] * hop - int(pad_s * sr))
        b = min(len(x), (on[-1] + 1) * hop + int(pad_s * sr))
        x = x[a:b]
    peak = np.abs(x).max()
    if peak > 0:
        x = x / peak * 10 ** (-3 / 20)
    return x.astype(np.float32)


def disguise(x, sr, pitch_st, formant_st):
    """Shift pitch and formants (semitones) independently via ffmpeg. Returns float32 at sr."""
    f = 2.0 ** (formant_st / 12.0)
    p = 2.0 ** (pitch_st / 12.0)
    with tempfile.TemporaryDirectory() as td:
        src = os.path.join(td, "in.wav")
        dst = os.path.join(td, "out.wav")
        sf.write(src, x, sr, subtype="PCM_16")
        filt = "asetrate=%d,aresample=%d,atempo=%.6f,rubberband=pitch=%.6f:formant=preserved" % (
            int(round(sr * f)), sr, 1.0 / f, p / f)
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", src, "-af", filt, "-ac", "1", "-ar", str(sr), dst],
                       check=True)
        y, _ = sf.read(dst, dtype="float32")
    peak = np.abs(y).max()
    return (y / peak * 10 ** (-3 / 20)).astype(np.float32) if peak > 0 else y


def _band(x, sr, lo, hi, order):
    return sg.sosfilt(sg.butter(order, [lo, hi], btype="band", fs=sr, output="sos"), x)


def _peq(x, sr, f0, gain_db, q=1.0):
    a = 10 ** (gain_db / 40)
    w0 = 2 * np.pi * f0 / sr
    al = np.sin(w0) / (2 * q)
    return sg.lfilter([1 + al * a, -2 * np.cos(w0), 1 - al * a], [1 + al / a, -2 * np.cos(w0), 1 - al / a], x)


def _compress(x, sr, thresh_db=-32.0, ratio=20.0, attack=0.0001, release=0.04, makeup_db=18.0):
    # Block-wise envelope (fast enough in numpy for a few seconds of speech).
    hop = 32
    env = np.sqrt(np.convolve(x ** 2, np.ones(hop) / hop, mode="same")) + 1e-9
    ka = np.exp(-1.0 / (attack * sr))
    kr = np.exp(-1.0 / (release * sr))
    e = np.empty_like(env)
    v = 0.0
    for i in range(0, len(env)):
        s = env[i]
        v = ka * v + (1 - ka) * s if s > v else kr * v + (1 - kr) * s
        e[i] = v
    lvl = 20 * np.log10(e)
    over = np.maximum(lvl - thresh_db, 0.0)
    g = -over * (1 - 1 / ratio) + makeup_db
    return x * 10 ** (g / 20)


def _load_sfx(name, sr):
    p = os.path.join(SFX, name)
    if not os.path.exists(p):
        return np.zeros(1, np.float32)
    y, s = sf.read(p, dtype="float32")
    if y.ndim > 1:
        y = y.mean(axis=1)
    if s != sr:
        y = sg.resample_poly(y, sr, s).astype(np.float32)
    return y


def radio_preview(x, sr, hiss_db=-30.0):
    """The take as the game will play it: squelch open, the line through the Radio bus with hiss
    under it, squelch tail (an approximation of App.radio_bus + RadioVoice)."""
    y = _band(x, sr, 380.0, 2900.0, 8)
    y = _peq(_peq(y, sr, 500.0, 3.0), sr, 1000.0, 5.0)
    y = _compress(y, sr)
    y = np.tanh(2.2 * y) / np.tanh(2.2)                       # overdrive
    y = _band(y, sr, 380.0, 3000.0, 4)
    y = np.clip(y * 10 ** (24 / 20) * 0.1, -0.89, 0.89)       # limiter: pre-gain then the ceiling
    hiss = _load_sfx("radio_hiss.wav", sr)
    if hiss.size > 1:
        reps = int(np.ceil(len(y) / len(hiss)))
        y = y + np.tile(hiss, reps)[:len(y)] * 10 ** (hiss_db / 20) * 4.0
    out = np.concatenate([_load_sfx("radio_open.wav", sr) * 0.6, y, _load_sfx("radio_close.wav", sr) * 0.6])
    peak = np.abs(out).max()
    return (out / peak * 0.9).astype(np.float32) if peak > 0 else out.astype(np.float32)


def write_mp3(x, sr, path):
    """Clean disguised take -> mp3 with no metadata (nothing about the device or the person)."""
    with tempfile.TemporaryDirectory() as td:
        src = os.path.join(td, "in.wav")
        sf.write(src, x, sr, subtype="PCM_16")
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", src, "-map_metadata", "-1", "-fflags", "+bitexact",
                        "-ac", "1", "-ar", "44100", "-b:a", "128k", path], check=True)
