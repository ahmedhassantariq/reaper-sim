"""Synthesize the explosion sounds (the user asked for designed sound; no
recordings are used, so nothing to license).

    python -P tools/sfx/synth_explosion.py assets/sfx

Writes 48 kHz 16-bit stereo WAVs:
  explosion_near.wav   ~300 m: sharp crack, chest-thump boom, rumble, debris
  explosion_far.wav    ~3-8 km: the same event after kilometres of air: the
                       crack softened to a thud (high frequencies absorbed),
                       longer rolling rumble with terrain echoes, no debris

How it is built (each part is a physical ingredient of a real recording):
  N-wave     the shock itself: an instant pressure jump, a linear fall
             through zero to a suction phase, back to ambient. Its length
             grows with distance (~5 ms near a 100 kg charge at a few
             hundred metres). Heard as the crack.
  boom       the fireball's expansion: low-frequency energy (20-90 Hz),
             noise filtered low with a ~1 s decay.
  rumble     the long tail: low-passed noise with slow random swells
             (turbulent burning, wind), 3-6 s.
  echoes     reflections off the escarpments: delayed, darker copies.
  debris     sparse clicks and short noise bursts falling 0.4-3 s later.
  air        absorption grows with frequency and distance: a one-pole
             low-pass whose cut-off falls with range (~3 kHz near,
             ~250 Hz at 5 km). ESTIMATES tuned by ear, not acoustics data.
"""
import math
import os
import sys
import wave

import numpy as np

SR = 48000
RNG = np.random.default_rng(1945)


def onepole_lp(x, fc):
    a = math.exp(-2 * math.pi * fc / SR)
    y = np.empty_like(x)
    acc = 0.0
    for i, v in enumerate(x):
        acc = (1 - a) * v + a * acc
        y[i] = acc
    return y


def lowpass(x, fc, order=2):
    for _ in range(order):
        x = onepole_lp(x, fc)
    return x


def highpass(x, fc):
    return x - lowpass(x, fc, 1)


def env_exp(n, tau_s, attack_s=0.002):
    t = np.arange(n) / SR
    a = np.clip(t / max(attack_s, 1e-6), 0, 1)
    return a * np.exp(-t / tau_s)


def place(buf, sig, t0, gain=1.0):
    i = int(t0 * SR)
    j = min(len(buf), i + len(sig))
    if i < len(buf):
        buf[i:j] += sig[: j - i] * gain


def n_wave(dur_s, peak=1.0):
    n = max(int(dur_s * SR), 8)
    w = np.linspace(peak, -peak, n)     # jump up, linear fall through zero to suction
    return np.concatenate([w, np.zeros(16)])


def swells(n, rate_hz, depth):
    """Slow random amplitude modulation (smoothed noise)."""
    k = max(int(n * rate_hz / SR) + 3, 4)
    pts = RNG.uniform(1 - depth, 1, k)
    return np.interp(np.linspace(0, k - 1, n), np.arange(k), pts)


def make(distance_m, length_s):
    n = int(length_s * SR)
    L = np.zeros(n)
    R = np.zeros(n)
    near = distance_m < 1000
    air_fc = 3200.0 / (1.0 + distance_m / 700.0)        # cut-off falls with range
    # --- the shock
    nw_len = 0.004 + distance_m * 2.5e-6                   # N-wave stretches with distance
    crack = n_wave(nw_len) * (1.0 if near else 0.55)
    crack = lowpass(np.concatenate([crack, np.zeros(SR // 50)]), air_fc * 2.0, 1)
    for buf, d in ((L, 0.0), (R, 0.00035)):
        place(buf, crack, 0.02 + d, 0.95)
    # --- boom: low noise thump
    b = RNG.standard_normal(int(2.5 * SR))
    b = lowpass(b, 90.0, 3) * env_exp(len(b), 0.55 if near else 0.9, 0.012)
    b /= np.abs(b).max() + 1e-9
    place(L, b, 0.025, 0.9)
    place(R, np.roll(b, 37), 0.025, 0.9)
    # --- rumble: long tail with swells, a little brighter near
    r_len = (4.0 if near else 6.5)
    for buf, seed_shift in ((L, 0), (R, 1)):
        r = RNG.standard_normal(int(r_len * SR))
        r = lowpass(r, (380.0 if near else 160.0), 2)
        r *= env_exp(len(r), 1.3 if near else 2.2, 0.08) * swells(len(r), 3.0, 0.6)
        r /= np.abs(r).max() + 1e-9
        place(buf, r, 0.06 + 0.01 * seed_shift, 0.55)
    # --- echoes off the escarpments (delays from a few km of terrain)
    for delay, g in ((0.85, 0.28), (1.9, 0.18), (3.1, 0.12)) if not near else ((0.45, 0.22), (1.2, 0.12)):
        e = lowpass(np.concatenate([b[: int(1.2 * SR)], np.zeros(10)]), 220.0, 2)
        place(L, e, 0.02 + delay, g)
        place(R, e, 0.02 + delay * 1.04, g)
    # --- debris: clicks and short bursts landing 0.4-3 s later (near only)
    if near:
        for _ in range(140):
            t = 0.35 + RNG.gamma(2.0, 0.45)
            if t > 3.6:
                continue
            m = int(RNG.uniform(0.004, 0.03) * SR)
            hit = RNG.standard_normal(m) * env_exp(m, RNG.uniform(0.002, 0.012), 0.0005)
            hit = highpass(hit, RNG.uniform(600, 2500))
            g = RNG.uniform(0.04, 0.16) * (1.0 - t / 4.0)
            pan = RNG.uniform(0, 1)
            place(L, hit, t, g * (1 - pan))
            place(R, hit, t, g * pan)
    # --- air absorption over the whole event, then normalise with headroom
    L = lowpass(L, air_fc, 1)
    R = lowpass(R, air_fc, 1)
    peak = max(np.abs(L).max(), np.abs(R).max(), 1e-9)
    st = np.stack([L, R], 1) / peak * (0.89 if near else 0.7)
    fade = np.ones(n)
    fade[-SR // 4:] = np.linspace(1, 0, SR // 4)
    return st * fade[:, None]


def write(path, st):
    data = (np.clip(st, -1, 1) * 32767).astype("<i2")
    with wave.open(path, "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(data.tobytes())


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else "assets/sfx"
    os.makedirs(out, exist_ok=True)
    for name, dist, length in (("explosion_near", 300.0, 5.0), ("explosion_far", 5000.0, 8.0)):
        st = make(dist, length)
        write(os.path.join(out, name + ".wav"), st)
        print(f"{name}: {length:.1f} s, peak {np.abs(st).max():.2f}")


if __name__ == "__main__":
    main()
