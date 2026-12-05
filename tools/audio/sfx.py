"""Synthesises the Order Up! SFX sprite.

Usage: python3 tools/audio/sfx.py
Writes assets/audio/sfx.ogg (mono, 44.1 kHz) and assets/audio/sfx.json with
{ name: { start, end, loop, volume } } regions (seconds). Each sound is
peak-normalised to -3 dBFS and followed by 0.2 s of silence; `volume` is a
suggested in-game Sound.Volume so the set sits together.
"""

from __future__ import annotations

import json
import os
import sys

import numpy as np
import soundfile as sf

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from synth import (  # noqa: E402
    SR, TAU, bandpass, bell, const, fade, hann_env, highpass, lowpass, mallet, mix_into, noise, normalize, note, osc,
    perc, seamless, sweep, tvec,
)

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
OUT_DIR = os.path.join(ROOT, "assets", "audio")
GAP = 0.2
rng = np.random.default_rng(20261205)


def blank(dur: float) -> np.ndarray:
    return np.zeros(int(round(dur * SR)))


# ------------------------------------------------------------------ one-shots


def grab():
    d = 0.12
    t = tvec(d)
    x = osc(sweep(380, 900, d, 0.6), (1, 0.25)) * perc(t, 0.004, 30)
    return fade(x, 0.002, 0.02)


def place():
    d = 0.12
    t = tvec(d)
    x = osc(sweep(250, 130, d, 0.5), (1, 0.3)) * perc(t, 0.002, 34)
    x += lowpass(noise(d, rng), 1400) * perc(t, 0.001, 120) * 0.5
    return fade(x, 0.001, 0.02)


def plate_add():
    d = 0.15
    t = tvec(d)
    x = np.zeros_like(t)
    for fr, amp, dec in ((2140, 1.0, 34), (3390, 0.55, 46), (5230, 0.3, 70)):
        x += amp * np.sin(TAU * fr * t) * perc(t, 0.001, dec)
    x += highpass(noise(d, rng), 4000) * perc(t, 0.0005, 300) * 0.25
    return fade(x, 0.0005, 0.02)


def chop():
    d = 0.11
    t = tvec(d)
    x = bandpass(noise(d, rng), 500, 1500) * perc(t, 0.001, 70) * 1.2
    x += osc(sweep(210, 120, d, 0.5)) * perc(t, 0.001, 46)
    x += highpass(noise(d, rng), 3000) * perc(t, 0.0005, 400) * 0.35
    return fade(x, 0.0005, 0.02)


def chop_done():
    x = blank(0.35)
    mix_into(x, mallet(note("C6"), 0.14, 0.9, 16), 0.0)
    mix_into(x, mallet(note("G6"), 0.24, 0.9, 11), 0.105)
    return fade(x, 0.001, 0.03)


def cook_done():
    return bell(note("G6"), 0.6, 5.5)


def burn_warn():
    x = blank(0.5)
    for at in (0.0, 0.26):
        d = 0.2
        t = tvec(d)
        beep = osc(const(note("B5"), d), (1, 0, 0.22, 0, 0.06)) * hann_env(len(t)) ** 0.45
        mix_into(x, fade(beep, 0.006, 0.03), at)
    return x


def burnt():
    d = 0.7
    t = tvec(d)
    n = noise(d, rng)
    x = bandpass(n, 4000, 9000) * perc(t, 0.004, 16) * 0.55
    x += bandpass(n, 1500, 5000) * perc(t, 0.008, 8) * 0.8
    x += bandpass(n, 300, 1500) * perc(t, 0.03, 5.5) * 0.9
    x += osc(sweep(320, 70, d, 0.7), (1, 0.3)) * perc(t, 0.01, 5) * 0.7
    return fade(x, 0.003, 0.12)


def wash():
    d = 0.5
    t = tvec(d)
    n = noise(d, rng)
    swish = 0.55 + 0.45 * np.sin(TAU * 5.0 * t - 1.2)
    x = bandpass(n, 1200, 5200) * swish * hann_env(len(t)) ** 0.5
    for _ in range(5):
        bd = rng.uniform(0.03, 0.06)
        f0 = rng.uniform(500, 900)
        fr = sweep(f0, f0 * 1.7, bd, 1.0)
        b = osc(fr) * hann_env(len(fr)) * 0.5
        mix_into(x, b, rng.uniform(0.02, d - 0.09))
    return fade(x, 0.02, 0.06)


def wash_done():
    x = blank(0.35)
    d = 0.11
    t = tvec(d)
    squeak = osc(sweep(1250, 2500, d, 1.4), (1, 0.2)) * hann_env(len(t)) ** 0.6
    mix_into(x, squeak, 0.0, 0.7)
    mix_into(x, bell(note("G7"), 0.2, 12), 0.1, 0.8)
    mix_into(x, bell(note("C8"), 0.18, 14), 0.16, 0.6)
    return fade(x, 0.002, 0.03)


def trash():
    d = 0.3
    t = tvec(d)
    x = np.zeros_like(t)
    for fr, amp, dec in ((176, 1.0, 16), (263, 0.6, 20), (417, 0.4, 26), (655, 0.2, 34)):
        x += amp * np.sin(TAU * fr * t) * perc(t, 0.002, dec)
    x += lowpass(noise(d, rng), 1800) * perc(t, 0.001, 90) * 0.7
    return fade(x, 0.001, 0.04)


def dash():
    d = 0.25
    t = tvec(d)
    n = noise(d, rng)
    u = t / d
    env = np.sin(np.clip(u / 0.3, 0, 1) * np.pi / 2) ** 2 * np.clip((1 - u) / 0.7, 0, 1) ** 1.5
    lo = bandpass(n, 400, 1400)
    mid = bandpass(n, 1200, 3200)
    hi_ = bandpass(n, 2800, 7000)
    x = lo * np.clip(1 - u * 2.2, 0, 1) + mid * np.clip(1 - np.abs(u - 0.45) * 2.6, 0, 1) + hi_ * np.clip(u * 1.8 - 0.5, 0, 1) * 0.8
    return fade(x * env, 0.01, 0.05)


def serve():
    x = blank(0.9)
    mix_into(x, bell(note("C7"), 0.9, 4.2), 0.0, 1.0)
    mix_into(x, bell(note("C6"), 0.5, 7.0, ((1, 1.0), (2.0, 0.3))), 0.0, 0.25)
    for i, n in enumerate(("E7", "G7", "C8", "E8")):
        mix_into(x, mallet(note(n), 0.16, 0.5, 20), 0.09 + i * 0.055, 0.34)
    return fade(x, 0.001, 0.1)


def wrong():
    d = 0.4
    t = tvec(d)
    f = sweep(215, 132, d, 0.8)
    x = osc(f, (1, 0.45, 0.3, 0.2, 0.12, 0.08))
    x = lowpass(x, 900) * (np.sin(np.clip(t / 0.02, 0, 1) * np.pi / 2) ** 2) * np.clip((d - t) / 0.16, 0, 1) ** 1.2
    return fade(x, 0.004, 0.05)


def order_new():
    x = blank(0.45)
    d = 0.07
    t = tvec(d)
    flick = highpass(noise(d, rng), 2500) * perc(t, 0.004, 55)
    flick += bandpass(noise(d, rng), 800, 2500) * perc(t, 0.012, 60) * 0.6
    mix_into(x, flick, 0.0, 0.6)
    mix_into(x, bell(note("A6"), 0.37, 9.0, ((1, 1.0), (2.0, 0.4), (3.01, 0.2))), 0.07, 0.9)
    mix_into(x, bell(note("E7"), 0.3, 11.0, ((1, 1.0), (2.0, 0.3))), 0.15, 0.55)
    return fade(x, 0.002, 0.05)


def order_expire():
    x = blank(0.7)
    notes = (("E4", 0.0, 0.2), ("D#4", 0.2, 0.2), ("D4", 0.4, 0.3))
    for i, (n, at, d) in enumerate(notes):
        t = tvec(d)
        f = const(note(n), d)
        if i == 2:
            f = f * (1 - 0.06 * (t / d) ** 2)  # final droop
        f = f * (1 + 0.012 * np.sin(TAU * 6.5 * t))
        u = t / d
        wah = np.sin(np.clip(u / 0.35, 0, 1) * np.pi / 2) * np.clip((1 - u) / 0.6, 0, 1) ** 0.7  # mute opens then closes
        tone = osc(f, (1, 0.5, 0.0, 0.0, 0.0)) + osc(f, (0, 0, 0.45, 0.3, 0.2, 0.12)) * wah
        env = np.sin(np.clip(u / 0.12, 0, 1) * np.pi / 2) ** 2 * np.clip((1 - u) / 0.35, 0, 1) ** 0.8
        mix_into(x, lowpass(tone, 2200) * env, at)
    return fade(x, 0.004, 0.06)


def ui_click():
    d = 0.08
    t = tvec(d)
    x = np.sin(TAU * 1750 * t) * perc(t, 0.0008, 95) + np.sin(TAU * 2900 * t) * perc(t, 0.0005, 160) * 0.4
    x += highpass(noise(d, rng), 5000) * perc(t, 0.0003, 500) * 0.3
    return fade(x, 0.0004, 0.015)


def ui_hover():
    d = 0.05
    t = tvec(d)
    x = np.sin(TAU * 2350 * t) * perc(t, 0.001, 130)
    return fade(x, 0.0008, 0.012)


def countdown():
    d = 0.25
    t = tvec(d)
    x = osc(const(note("E5"), d), (1, 0.3, 0.12)) * perc(t, 0.005, 9) * np.clip((d - t) / 0.06, 0, 1)
    return fade(x, 0.003, 0.03)


def go():
    x = blank(0.8)
    for n, g_ in (("C5", 0.8), ("E5", 0.7), ("G5", 0.7), ("C6", 0.9), ("E6", 0.5)):
        d = 0.8
        t = tvec(d)
        tone = osc(const(note(n), d), (1, 0.4, 0.25, 0.1)) * perc(t, 0.004, 4.2)
        mix_into(x, tone, 0.0, g_ * 0.5)
        mix_into(x, mallet(note(n) * 2, 0.5, 0.8, 8), 0.0, g_ * 0.3)
    mix_into(x, mallet(note("G7"), 0.3, 0.5, 12), 0.06, 0.2)
    mix_into(x, mallet(note("C8"), 0.3, 0.5, 12), 0.12, 0.18)
    return fade(lowpass(x, 9000), 0.002, 0.12)


def time_low():
    d = 0.15
    t = tvec(d)
    x = np.sin(TAU * 1980 * t) * perc(t, 0.0008, 75) + np.sin(TAU * 1210 * t) * perc(t, 0.0008, 55) * 0.7
    x += bandpass(noise(d, rng), 1500, 4000) * perc(t, 0.0005, 260) * 0.4
    return fade(x, 0.0005, 0.03)


def round_end():
    x = blank(1.6)
    # pea whistle: fast trill on a high tone
    d = 0.42
    t = tvec(d)
    f = 2250 * (1 + 0.035 * np.sign(np.sin(TAU * 31 * t)) * 0.5 + 0.02 * np.sin(TAU * 31 * t))
    wh = osc(f, (1, 0.12)) * (0.72 + 0.28 * np.sin(TAU * 31 * t)) * np.sin(np.clip(t / 0.03, 0, 1) * np.pi / 2) ** 2 * np.clip((d - t) / 0.08, 0, 1)
    wh += bandpass(noise(d, rng), 1800, 5000) * 0.08 * np.clip((d - t) / 0.08, 0, 1)
    mix_into(x, wh, 0.0, 0.55)

    def brass(n, d_, g_):
        t_ = tvec(d_)
        f_ = const(note(n), d_) * (1 + 0.004 * np.sin(TAU * 5.5 * t_))
        tone = osc(f_, (1, 0.6, 0.42, 0.3, 0.2, 0.12, 0.07))
        env = np.sin(np.clip(t_ / 0.025, 0, 1) * np.pi / 2) ** 2 * np.exp(-t_ * 1.6) * np.clip((d_ - t_) / 0.08, 0, 1)
        return lowpass(tone, 3600) * env * g_

    for n, at, d_ in (("G5", 0.5, 0.13), ("C6", 0.63, 0.13), ("E6", 0.76, 0.13)):
        mix_into(x, brass(n, d_ + 0.05, 0.8), at)
    for n, g_ in (("C5", 0.55), ("G5", 0.6), ("E6", 0.6), ("G6", 0.9)):
        mix_into(x, brass(n, 0.71, g_), 0.89)
    mix_into(x, mallet(note("C8"), 0.4, 0.5, 9), 0.9, 0.2)
    return fade(x, 0.003, 0.15)


def star():
    x = blank(0.5)
    mix_into(x, mallet(note("E6"), 0.1, 0.8, 22), 0.0, 0.6)
    mix_into(x, bell(note("A6"), 0.45, 6.5, ((1, 1.0), (2.0, 0.45), (3.0, 0.2), (4.2, 0.12))), 0.05, 1.0)
    mix_into(x, mallet(note("E7"), 0.3, 0.5, 12), 0.1, 0.35)
    mix_into(x, mallet(note("A7"), 0.3, 0.5, 12), 0.15, 0.25)
    return fade(x, 0.001, 0.06)


def streak():
    x = blank(0.4)
    for i, n in enumerate(("C6", "E6", "G6", "C7")):
        last = i == 3
        mix_into(x, mallet(note(n), 0.2 if last else 0.11, 0.9, 9 if last else 20), i * 0.065, 1.0 if last else 0.8)
    return fade(x, 0.001, 0.04)


# ------------------------------------------------------------------ loops


def sizzle():
    d, xf = 2.0, 0.3
    total = d + xf
    t = tvec(total)
    n = noise(total, rng)
    bed = bandpass(n, 1800, 7000) * 0.6 + highpass(n, 6500) * 0.12
    # slow random level wobble so it breathes
    wob = lowpass(noise(total, rng), 6) * 6
    bed *= np.clip(0.75 + wob, 0.4, 1.2)
    # crackle: sparse sharp pops
    pops = np.zeros_like(t)
    for _ in range(int(total * 26)):
        at = rng.uniform(0, total - 0.01)
        pd = rng.uniform(0.002, 0.007)
        k = int(pd * SR)
        p = rng.standard_normal(k) * np.exp(-np.arange(k) / (k * 0.3)) * rng.uniform(0.4, 1.4)
        mix_into(pops, p, at)
    x = bed + lowpass(highpass(pops, 1800), 9000) * 0.55
    return seamless(x, xf)


def boil():
    d, xf = 2.0, 0.3
    total = d + xf
    n = noise(total, rng)
    bed = bandpass(n, 250, 900) * 0.35 + lowpass(n, 220) * 0.25
    bed = seamless(bed, xf)
    x = bed.copy()
    L = len(x)
    # bubbles wrap around the loop point so the loop stays seamless
    for _ in range(46):
        bd = rng.uniform(0.035, 0.085)
        f0 = rng.uniform(260, 620)
        fr = sweep(f0, f0 * rng.uniform(1.5, 2.1), bd, 1.2)
        k = len(fr)
        b = osc(fr, (1, 0.2)) * hann_env(k) * rng.uniform(0.35, 1.0)
        at = int(rng.uniform(0, L))
        idx = (at + np.arange(k)) % L
        np.add.at(x, idx, b)
    return x


SOUNDS = [
    # name, generator, loop, suggested volume
    ("grab", grab, False, 0.5),
    ("place", place, False, 0.5),
    ("plate_add", plate_add, False, 0.45),
    ("chop", chop, False, 0.55),
    ("chop_done", chop_done, False, 0.5),
    ("sizzle", sizzle, True, 0.22),
    ("boil", boil, True, 0.28),
    ("cook_done", cook_done, False, 0.55),
    ("burn_warn", burn_warn, False, 0.3),
    ("burnt", burnt, False, 0.5),
    ("wash", wash, False, 0.4),
    ("wash_done", wash_done, False, 0.45),
    ("trash", trash, False, 0.5),
    ("dash", dash, False, 0.35),
    ("serve", serve, False, 0.7),
    ("wrong", wrong, False, 0.35),
    ("order_new", order_new, False, 0.5),
    ("order_expire", order_expire, False, 0.35),
    ("ui_click", ui_click, False, 0.4),
    ("ui_hover", ui_hover, False, 0.2),
    ("countdown", countdown, False, 0.45),
    ("go", go, False, 0.6),
    ("time_low", time_low, False, 0.4),
    ("round_end", round_end, False, 0.6),
    ("star", star, False, 0.6),
    ("streak", streak, False, 0.5),
]


def build():
    os.makedirs(OUT_DIR, exist_ok=True)
    lead = 0.1
    parts = [np.zeros(int(lead * SR))]
    pos = len(parts[0])
    regions = {}
    report = []
    for name, gen, loop, vol in SOUNDS:
        x = np.asarray(gen(), dtype=np.float64)
        x = x - np.mean(x) if loop else x
        x = normalize(x, -3.0)
        start = pos / SR
        end = (pos + len(x)) / SR
        regions[name] = {"start": round(start, 4), "end": round(end, 4), "loop": loop, "volume": vol}
        parts.append(x)
        gap = np.zeros(int(GAP * SR))
        parts.append(gap)
        pos += len(x) + len(gap)
        rms = float(np.sqrt(np.mean(x**2)))
        spec = np.abs(np.fft.rfft(x * np.hanning(len(x))))
        fr = np.fft.rfftfreq(len(x), 1 / SR)
        centroid = float(np.sum(spec * fr) / max(np.sum(spec), 1e-9))
        edge = max(abs(x[0]), abs(x[-1]))
        loop_jump = abs(x[0] - x[-1]) if loop else 0.0
        report.append((name, len(x) / SR, 20 * np.log10(np.max(np.abs(x))), 20 * np.log10(rms + 1e-12), centroid, edge, loop_jump))
    audio = np.concatenate(parts)
    assert np.max(np.abs(audio)) <= 0.72, "unexpected peak"

    path = os.path.join(OUT_DIR, "sfx.ogg")
    with sf.SoundFile(path, "w", samplerate=SR, channels=1, format="OGG", subtype="VORBIS", compression_level=0.25) as fh:
        for i in range(0, len(audio), SR):  # chunked writes avoid a libsndfile vorbis crash on long buffers
            fh.write(audio[i : i + SR].astype(np.float32))
    with open(os.path.join(OUT_DIR, "sfx.json"), "w") as fh:
        json.dump(regions, fh, indent="\t")
        fh.write("\n")

    print(f"wrote {path}: {len(audio) / SR:.2f}s, {os.path.getsize(path) / 1024:.0f} KB, {len(SOUNDS)} sounds")
    print(f"{'name':13s} {'dur':>5s} {'peak':>6s} {'rms':>6s} {'centroid':>8s} {'edge':>7s} {'loopjmp':>7s}")
    for name, dur, peak, rms, cen, edge, lj in report:
        print(f"{name:13s} {dur:5.2f} {peak:6.1f} {rms:6.1f} {cen:8.0f} {edge:7.4f} {lj:7.4f}")

    # decode check: lengths and region alignment survive the codec
    dec, sr2 = sf.read(path)
    print(f"decoded: sr={sr2} len={len(dec) / sr2:.3f}s (source {len(audio) / SR:.3f}s) peak={np.max(np.abs(dec)):.3f}")
    worst = 0.0
    for name, r in regions.items():
        a, b = int(r["start"] * SR), int(r["end"] * SR)
        gap = dec[b + int(0.05 * SR) : b + int(0.15 * SR)]
        worst = max(worst, float(np.max(np.abs(gap))) if len(gap) else 0.0)
        seg = dec[a:b]
        assert np.max(np.abs(seg)) > 0.3, f"{name} region looks empty after decode"
    print(f"max level inside inter-sound gaps after decode: {worst:.5f}")


if __name__ == "__main__":
    build()
