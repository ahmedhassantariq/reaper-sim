"""Radio furniture sounds (synthesized, no recordings) for mission/radio_voice.gd.

    python -P tools/sfx/synth_radio.py assets/sfx

  radio_open.wav   key-up: a short click and a burst of static as the squelch opens (~80 ms)
  radio_close.wav  squelch tail: the static burst after the other station unkeys (~180 ms)
  radio_hiss.wav   2 s of band-limited static, loopable, played quietly under a transmission

All three are band-limited to the radio band (330 Hz - 2.9 kHz) like the voice chain, so they sit
in the same place. Levels and lengths are estimates tuned against the user's reference clip.
"""
import os
import sys

import numpy as np
import scipy.io.wavfile as wf
import scipy.signal as sg

SR = 22050
rng = np.random.default_rng(21)


def band(x, lo=330.0, hi=2900.0, order=4):
    return sg.sosfilt(sg.butter(order, [lo, hi], btype="band", fs=SR, output="sos"), x)


def noise(n):
    return band(rng.standard_normal(n))


def norm(x, peak):
    return x / max(np.abs(x).max(), 1e-9) * peak


def click(freq=1800.0, ms=12.0):
    t = np.arange(int(SR * ms / 1000)) / SR
    return np.sin(2 * np.pi * freq * t) * np.exp(-t * 380)


def save(path, x):
    wf.write(path, SR, (np.clip(x, -1, 1) * 32767).astype(np.int16))


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else "assets/sfx"
    os.makedirs(out, exist_ok=True)
    # Key-up: click, then static that settles as the carrier comes up.
    n = int(0.08 * SR)
    st = noise(n) * np.linspace(1.0, 0.25, n) ** 1.2
    c = click()
    st[:len(c)] += c * 2.5
    save(os.path.join(out, "radio_open.wav"), norm(st, 0.55))
    # Squelch tail: the classic "kssh" after release, falling off fast.
    n = int(0.18 * SR)
    tail = noise(n) * np.exp(-np.linspace(0, 4.0, n)) * (1 + 0.3 * np.sin(np.linspace(0, 60, n)))
    c2 = click(1400.0, 8.0)
    tail[-len(c2):] += c2 * 0.8
    save(os.path.join(out, "radio_close.wav"), norm(tail, 0.6))
    # Hiss: 2 s, cross-faded end into start so it loops without a seam.
    n = 2 * SR
    f = int(0.1 * SR)
    h = noise(n + f)
    h[:f] = h[:f] * np.linspace(0, 1, f) + h[n:n + f] * np.linspace(1, 0, f)
    save(os.path.join(out, "radio_hiss.wav"), norm(h[:n], 0.5))
    print("radio sounds written to", out)


if __name__ == "__main__":
    main()
