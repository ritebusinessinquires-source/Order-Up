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


# ------------------------------------------------------------------ second batch (appended; keep order)


def _ar(t, d, a, r, p=1.0):
    """Smooth attack over `a` seconds, release over the last `r` seconds."""
    return np.sin(np.clip(t / a, 0, 1) * np.pi / 2) ** 2 * np.clip((d - t) / r, 0, 1) ** p


def _curve(d, us, vs):
    t = tvec(d)
    return np.interp(t / d, us, vs)


def _clink(f, d=0.22, dec=28.0, bright=1.0):
    """Ceramic plate clink (same partial family as plate_add)."""
    t = tvec(d)
    x = np.zeros_like(t)
    for ratio, amp, k in ((1, 1.0, 1.0), (1.59, 0.55, 1.35), (2.47, 0.3 * bright, 2.0), (3.3, 0.12 * bright, 2.8)):
        x += amp * np.sin(TAU * f * ratio * t) * perc(t, 0.001, dec * k)
    x += highpass(noise(d, rng), 4000) * perc(t, 0.0005, 300) * 0.2 * bright
    return fade(x, 0.0005, 0.02)


def _coin(f, d=0.5, dec=9.0):
    """Bright little coin ring: a fifth-stacked metal ping with a slow shimmer."""
    t = tvec(d)
    x = np.zeros_like(t)
    for ratio, amp, k in ((1, 1.0, 1.0), (1.006, 0.4, 1.0), (1.498, 0.7, 1.2), (2.51, 0.25, 2.0), (3.9, 0.1, 2.9)):
        if f * ratio < SR * 0.45:
            x += amp * np.sin(TAU * f * ratio * t) * perc(t, 0.001, dec * k)
    x += highpass(noise(d, rng), 5000) * perc(t, 0.0004, 400) * 0.2
    return fade(x, 0.0005, 0.04)


def _voice(f0, formants, nharm=24, tilt=1.0):
    """Additive 'vocal' source: harmonics of f0 weighted by moving formant resonances.
    formants: iterable of (centre Hz (scalar or array), bandwidth Hz, gain)."""
    ph = TAU * np.cumsum(f0) / SR
    out = np.zeros_like(ph)
    for k in range(1, nharm + 1):
        fk = k * f0
        amp = np.zeros_like(ph)
        for fc, bw, g in formants:
            amp += g / (1 + ((fk - fc) / bw) ** 2)
        amp = np.where(fk < SR * 0.4, amp, 0.0) / k**tilt
        out += amp * np.sin(k * ph)
    return out


def _brass(n, d, g):
    t = tvec(d)
    f = const(note(n), d) * (1 + 0.004 * np.sin(TAU * 5.5 * t))
    tone = osc(f, (1, 0.6, 0.42, 0.3, 0.2, 0.12, 0.07))
    env = np.sin(np.clip(t / 0.022, 0, 1) * np.pi / 2) ** 2 * np.exp(-t * 1.6) * np.clip((d - t) / 0.07, 0, 1)
    return lowpass(tone, 3400) * env * g


def crate():
    x = blank(0.32)
    d = 0.16
    t = tvec(d)
    thunk = osc(sweep(170, 105, d, 0.5), (1, 0.3)) * perc(t, 0.002, 28)
    thunk += np.sin(TAU * 310 * t) * perc(t, 0.002, 40) * 0.5 + np.sin(TAU * 545 * t) * perc(t, 0.001, 60) * 0.25
    thunk += bandpass(noise(d, rng), 300, 1400) * perc(t, 0.001, 90) * 0.8
    mix_into(x, thunk, 0.0)
    pd = 0.12
    tp = tvec(pd)
    pop = osc(sweep(420, 980, pd, 0.6), (1, 0.2)) * perc(tp, 0.004, 30)
    mix_into(x, pop, 0.13, 0.75)
    return fade(x, 0.001, 0.04)


def plate_pick():
    return _clink(1880, 0.24, 24)


def plate_stack():
    x = blank(0.42)
    for (at, f), g_ in zip(((0.0, 1720), (0.085, 1930), (0.165, 2180)), (0.8, 0.9, 1.0)):
        mix_into(x, _clink(f, 0.22, 30), at, g_)
        td = 0.05
        tt = tvec(td)
        mix_into(x, lowpass(noise(td, rng), 900) * perc(tt, 0.001, 110), at, 0.3)
    return fade(x, 0.0005, 0.04)


def plate_back():
    d = 0.75
    x = blank(d)
    ats = np.sort(rng.uniform(0.0, 0.48, 7))
    for at in ats:
        mix_into(x, _clink(rng.uniform(1300, 2500), 0.2, 34, 0.6), float(at), rng.uniform(0.4, 0.95))
    t = tvec(d)
    rumble = bandpass(noise(d, rng), 400, 1600) * np.clip(0.5 + lowpass(noise(d, rng), 18) * 9, 0, 1.5) * _ar(t, d, 0.02, 0.4)
    x += rumble * 0.35
    return fade(lowpass(x, 7000), 0.001, 0.12)


def _chop(f0, f1, lo, hi, body_dec, res_f, res_amp):
    d = 0.11
    t = tvec(d)
    x = bandpass(noise(d, rng), lo, hi) * perc(t, 0.001, 70) * 1.2
    x += osc(sweep(f0, f1, d, 0.5)) * perc(t, 0.001, body_dec)
    x += np.sin(TAU * res_f * t) * perc(t, 0.001, 60) * res_amp
    x += highpass(noise(d, rng), 3000) * perc(t, 0.0005, 400) * 0.35
    return fade(x, 0.0005, 0.02)


def chop2():
    return _chop(250, 140, 650, 1900, 52, 430, 0.3)


def chop3():
    return _chop(180, 105, 400, 1200, 40, 300, 0.35)


def sear():
    d = 0.55
    t = tvec(d)
    n = noise(d, rng)
    x = bandpass(n, 3000, 9500) * perc(t, 0.006, 6.5)
    x += highpass(n, 7000) * perc(t, 0.003, 14) * 0.4
    x += bandpass(n, 1200, 3000) * perc(t, 0.004, 18) * 0.35
    pops = np.zeros_like(t)
    for _ in range(12):
        at = rng.uniform(0.01, 0.35)
        k = int(rng.uniform(0.002, 0.006) * SR)
        p = rng.standard_normal(k) * np.exp(-np.arange(k) / (k * 0.3)) * rng.uniform(0.4, 1.2) * (1 - at / 0.45)
        mix_into(pops, p, at)
    x += lowpass(highpass(pops, 1800), 9000) * 0.3
    return fade(x, 0.003, 0.12)


def plop():
    x = blank(0.32)
    hd = 0.06
    mix_into(x, osc(sweep(260, 150, hd, 0.7)) * hann_env(int(round(hd * SR))), 0.0, 0.6)
    sd = 0.12
    ts = tvec(sd)
    mix_into(x, bandpass(noise(sd, rng), 1500, 5000) * perc(ts, 0.004, 45), 0.01, 0.22)
    bd = 0.12
    tb = tvec(bd)
    mix_into(x, osc(sweep(330, 1050, bd, 1.6), (1, 0.15)) * perc(tb, 0.006, 24), 0.045, 1.0)
    b2 = sweep(600, 1300, 0.05, 1.2)
    mix_into(x, osc(b2) * hann_env(len(b2)), 0.18, 0.35)
    return fade(x, 0.002, 0.04)


def fire_start():
    d = 0.85
    t = tvec(d)
    u = t / d
    n = noise(d, rng)
    env = np.sin(np.clip(u / 0.35, 0, 1) * np.pi / 2) ** 2 * np.clip((1 - u) / 0.65, 0, 1) ** 1.6
    flutter = np.clip(1 + lowpass(noise(d, rng), 22) * 9, 0.4, 1.6)
    x = bandpass(n, 120, 700) * 1.6
    x += bandpass(n, 600, 2400) * np.clip(u * 2.2, 0, 1) * 0.6
    x += bandpass(n, 2200, 6000) * np.clip(1 - np.abs(u - 0.4) * 3, 0, 1) * 0.25
    x = x * env * flutter
    x += osc(sweep(70, 135, d, 0.8), (1, 0.3)) * env * 0.35
    return fade(x, 0.02, 0.15)


def fire_loop():
    d, xf = 2.0, 0.3
    total = d + xf
    n = noise(total, rng)
    bed = bandpass(n, 100, 700) * 0.9 + bandpass(n, 700, 2500) * 0.18
    bed *= np.clip(0.8 + lowpass(noise(total, rng), 7) * 7, 0.4, 1.3)
    bed = seamless(bed, xf)
    L = len(bed)
    # crackles are placed with wrap-around, then filtered on a doubled buffer so the
    # filter state is continuous across the loop point
    pops = np.zeros(L)
    for _ in range(34):
        k = int(rng.uniform(0.003, 0.012) * SR)
        p = rng.standard_normal(k) * np.exp(-np.arange(k) / (k * 0.3)) * rng.uniform(0.3, 1.3) ** 2
        idx = (int(rng.uniform(0, L)) + np.arange(k)) % L
        np.add.at(pops, idx, p)
    pops = bandpass(np.tile(pops, 2), 500, 5000)[L:]
    return bed + pops * 0.3


def spray():
    d = 0.5
    t = tvec(d)
    n = noise(d, rng)
    x = bandpass(n, 2500, 9000) + bandpass(n, 900, 2500) * 0.3
    x *= _ar(t, d, 0.035, 0.14) * np.clip(1 + lowpass(noise(d, rng), 30) * 5, 0.6, 1.4)
    return fade(x, 0.005, 0.05)


def fire_out():
    x = blank(1.15)
    d = 0.75
    t = tvec(d)
    u = t / d
    n = noise(d, rng)
    fz = bandpass(n, 2500, 9000) * np.clip(1 - u * 1.3, 0, 1) + bandpass(n, 900, 3500) * np.clip(u * 1.5, 0, 1) * 0.9
    sputter = 1 - 0.5 * np.clip((u - 0.35) / 0.65, 0, 1) * (0.5 + 0.5 * np.sin(TAU * 17 * t))
    fz = fz * perc(t, 0.01, 3.8) * sputter * np.clip((d - t) / 0.2, 0, 1)
    mix_into(x, fz, 0.0)
    mix_into(x, bell(note("E7"), 0.42, 9.0, ((1, 1.0), (2.0, 0.35), (3.01, 0.12))), 0.68, 0.4)
    mix_into(x, mallet(note("B7"), 0.25, 0.5, 14), 0.77, 0.2)
    return fade(x, 0.004, 0.08)


def portal():
    x = blank(0.85)
    zd = 0.42
    tz = tvec(zd)
    f = sweep(240, 2100, zd, 1.5) * (1 + 0.03 * np.sin(TAU * 24 * tz))
    z = osc(f, (1, 0.3, 0.1)) * _ar(tz, zd, 0.05, 0.12) * (0.75 + 0.25 * np.sin(TAU * 24 * tz))
    mix_into(x, lowpass(z, 5000), 0.0, 0.7)
    wd = 0.5
    mix_into(x, bandpass(noise(wd, rng), 800, 4000) * hann_env(int(round(wd * SR))), 0.0, 0.3)
    for i, nn in enumerate(("E7", "B7", "G#7", "E8", "B7")):
        mix_into(x, mallet(note(nn) * (1 + 0.004 * i), 0.22, 0.5, 13), 0.33 + i * 0.06, 0.3)
    return fade(x, 0.004, 0.08)


def shuffle():
    d = 0.5
    x = blank(d)
    t = tvec(d)
    for i in range(16):
        at = 0.02 + 0.4 * (i / 15) ** 0.85
        td = 0.02
        tt = tvec(td)
        tick = bandpass(noise(td, rng), 1800, 6500) * perc(tt, 0.0005, 380)
        mix_into(x, tick, at, 0.45 + 0.55 * np.sin(np.pi * i / 15))
    whirl = bandpass(noise(d, rng), 500, 2500) * (0.5 + 0.5 * np.sin(TAU * 4.5 * t - np.pi / 2)) * hann_env(len(t))
    x += whirl * 0.4
    kd = 0.05
    tk = tvec(kd)
    mix_into(x, osc(sweep(300, 180, kd, 0.6)) * perc(tk, 0.001, 60), 0.44, 0.5)
    return fade(x, 0.003, 0.03)


def slide():
    d = 0.42
    t = tvec(d)
    n = noise(d, rng)
    grain = np.abs(lowpass(noise(d, rng), 90))
    grain /= np.mean(grain)
    x = bandpass(n, 350, 1500) + bandpass(n, 1500, 3500) * 0.25 + bandpass(n, 470, 640) * 0.9
    x = x * grain * hann_env(len(t)) ** 0.6
    kd = 0.05
    tk = tvec(kd)
    mix_into(x, osc(sweep(230, 150, kd, 0.6), (1, 0.3)) * perc(tk, 0.001, 60), 0.36, 0.5)
    return fade(x, 0.01, 0.04)


def boost():
    x = blank(0.65)
    names = ("C5", "E5", "G5", "C6", "E6", "G6", "C7")
    for i, nn in enumerate(names):
        last = i == len(names) - 1
        mix_into(x, mallet(note(nn), 0.32 if last else 0.16, 0.8, 9 if last else 18), i * 0.05, 0.6 + 0.06 * i)
    rd = 0.4
    tr = tvec(rd)
    mix_into(x, osc(sweep(260, 1040, rd, 1.3), (1, 0.2)) * _ar(tr, rd, 0.1, 0.1), 0.0, 0.18)
    return fade(x, 0.001, 0.05)


def bridge():
    x = blank(0.75)
    d = 0.4
    t = tvec(d)
    clunk = osc(sweep(95, 58, d, 0.5), (1, 0.4, 0.15)) * perc(t, 0.003, 11)
    for fr, amp, dec in ((142, 0.6, 16), (228, 0.4, 22), (367, 0.22, 30)):
        clunk += amp * np.sin(TAU * fr * t) * perc(t, 0.002, dec)
    clunk += lowpass(noise(d, rng), 900) * perc(t, 0.001, 70) * 0.9
    mix_into(x, clunk, 0.0)
    for i in range(9):
        td = 0.06
        tt = tvec(td)
        f = rng.uniform(2300, 4200)
        tick = (np.sin(TAU * f * tt) + 0.5 * np.sin(TAU * 1.47 * f * tt)) * perc(tt, 0.0005, 90)
        mix_into(x, tick, 0.14 + i * 0.05 + rng.uniform(-0.012, 0.012), 0.3 * (1 - i / 12))
    return fade(x, 0.001, 0.06)


def lights_off():
    d = 0.75
    t = tvec(d)
    f = sweep(230, 65, d, 0.8) * (1 + 0.01 * np.sin(TAU * 9 * t))
    x = lowpass(osc(f, (1, 0.5, 0.33, 0.2, 0.12, 0.08)), 1100) * _ar(t, d, 0.015, 0.5, 1.3)
    cd = 0.03
    tc = tvec(cd)
    mix_into(x, bandpass(noise(cd, rng), 1000, 3500) * perc(tc, 0.0005, 200), 0.0, 0.35)
    return fade(x, 0.002, 0.06)


def lights_on():
    x = blank(0.65)
    cd = 0.05
    tc = tvec(cd)
    flick = np.sin(TAU * 2600 * tc) * perc(tc, 0.0005, 140) * 0.6 + highpass(noise(cd, rng), 4000) * perc(tc, 0.0003, 400) * 0.3
    mix_into(x, flick, 0.0)
    hd = 0.6
    th = tvec(hd)
    hum = lowpass(osc(sweep(75, 190, hd, 0.5), (1, 0.5, 0.3, 0.18, 0.1)), 1400) * _ar(th, hd, 0.12, 0.25)
    mix_into(x, hum, 0.03, 0.5)
    mix_into(x, mallet(note("E7"), 0.3, 0.5, 10), 0.2, 0.3)
    return fade(x, 0.0005, 0.06)


def window():
    x = blank(0.85)
    sd = 0.26
    ts = tvec(sd)
    u = ts / sd
    n = noise(sd, rng)
    s = bandpass(n, 500, 1800) * (1 - u) + bandpass(n, 1500, 4500) * u
    s = s * _ar(ts, sd, 0.03, 0.04) * (0.6 + 0.4 * np.sin(TAU * 38 * ts))
    mix_into(x, s, 0.0, 1.0)
    kd = 0.07
    tk = tvec(kd)
    thunk = osc(sweep(200, 120, kd, 0.5), (1, 0.3)) * perc(tk, 0.001, 50) + lowpass(noise(kd, rng), 1200) * perc(tk, 0.001, 120) * 0.5
    mix_into(x, thunk, 0.25, 0.7)
    mix_into(x, bell(note("A6"), 0.5, 7.0, ((1, 1.0), (2.0, 0.4), (3.01, 0.18))), 0.33, 0.9)
    return fade(x, 0.004, 0.06)


def coin():
    return _coin(note("E7"), 0.5, 9.0)


def purchase():
    x = blank(0.85)
    kd = 0.08
    tk = tvec(kd)
    ka = bandpass(noise(kd, rng), 700, 2800) * perc(tk, 0.001, 80) + osc(sweep(220, 140, kd, 0.5)) * perc(tk, 0.001, 50) * 0.8
    mix_into(x, ka, 0.0, 1.6)
    cd = 0.04
    tc = tvec(cd)
    mix_into(x, bandpass(noise(cd, rng), 1500, 4000) * perc(tc, 0.0005, 160), 0.07, 0.9)
    mix_into(x, _coin(note("C7"), 0.7, 6.0), 0.13, 1.0)
    mix_into(x, _coin(note("E7"), 0.6, 7.5), 0.135, 0.6)
    return fade(x, 0.001, 0.08)


def _pop():
    d = 0.11
    t = tvec(d)
    x = osc(sweep(300, 760, d, 0.6), (1, 0.18)) * perc(t, 0.006, 34)
    x += lowpass(noise(d, rng), 2500) * perc(t, 0.001, 200) * 0.12
    return fade(x, 0.002, 0.02)


def ui_open():
    return _pop()


def ui_close():
    return fade(_pop()[::-1].copy(), 0.004, 0.004)


def ui_toggle():
    x = blank(0.17)
    for at, f, g_ in ((0.0, 1500, 1.0), (0.085, 1120, 0.85)):
        td = 0.08
        tt = tvec(td)
        tick = np.sin(TAU * f * tt) * perc(tt, 0.0008, 110) + np.sin(TAU * 2.4 * f * tt) * perc(tt, 0.0005, 220) * 0.3
        mix_into(x, tick, at, g_)
    return fade(x, 0.0005, 0.015)


def _boop(nn, d):
    t = tvec(d)
    x = osc(const(note(nn), d), (1, 0.25, 0.08)) * perc(t, 0.006, 14) * np.clip((d - t) / 0.04, 0, 1)
    mix_into(x, mallet(note(nn) * 2, d, 0.5, 20), 0.0, 0.2)
    return x


def queue_join():
    x = blank(0.33)
    mix_into(x, _boop("G5", 0.13), 0.0, 0.9)
    mix_into(x, _boop("C6", 0.2), 0.12, 1.0)
    return fade(x, 0.002, 0.03)


def queue_leave():
    x = blank(0.33)
    mix_into(x, _boop("C6", 0.13), 0.0, 0.9)
    mix_into(x, _boop("G5", 0.2), 0.12, 1.0)
    return fade(x, 0.002, 0.03)


def launch():
    x = blank(1.15)
    d = 1.0
    t = tvec(d)
    u = t / d
    n = noise(d, rng)
    env = u**1.3 * np.clip((1 - u) / 0.08, 0, 1) ** 0.7
    w = bandpass(n, 300, 1200) * np.clip(1 - u * 1.4, 0, 1) + bandpass(n, 1000, 3200) * np.clip(1 - np.abs(u - 0.6) * 2.2, 0, 1)
    w += bandpass(n, 2800, 7500) * np.clip(u * 2.2 - 1.1, 0, 1) * 0.8
    f = sweep(110, 1500, d, 2.2) * (1 + 0.02 * np.sin(TAU * 18 * t))
    tone = osc(f, (1, 0.3, 0.1)) * (0.8 + 0.2 * np.sin(TAU * (6 * t + 9 * t**2)))
    mix_into(x, (w + tone * 0.4) * env, 0.0)
    mix_into(x, mallet(note("G7"), 0.18, 0.5, 16), 0.97, 0.25)
    return fade(x, 0.01, 0.05)


def tip():
    x = blank(0.85)
    mix_into(x, _coin(note("B6"), 0.25, 14.0), 0.0, 0.8)
    mix_into(x, _coin(note("E7"), 0.55, 8.0), 0.08, 1.0)
    for i, nn in enumerate(("G#7", "B7", "E8")):
        mix_into(x, mallet(note(nn), 0.25, 0.5, 13), 0.2 + i * 0.07, 0.3)
    for at in (0.43, 0.51, 0.6):
        mix_into(x, bell(rng.uniform(4000, 6500), 0.16, 20.0, ((1, 1.0), (1.5, 0.4))), at, 0.2)
    return fade(x, 0.0005, 0.08)


def new_best():
    x = blank(1.14)
    for nn, at, d_ in (("C6", 0.0, 0.1), ("E6", 0.09, 0.1), ("G6", 0.18, 0.1), ("G6", 0.3, 0.12)):
        mix_into(x, _brass(nn, d_ + 0.04, 0.8), at)
        mix_into(x, mallet(note(nn) * 2, 0.14, 0.5, 18), at, 0.18)
    for nn, g_ in (("C5", 0.5), ("E6", 0.55), ("G6", 0.6), ("C7", 0.9)):
        mix_into(x, _brass(nn, 0.7, g_), 0.44)
    for i, nn in enumerate(("C8", "G7", "C8", "E8")):
        mix_into(x, mallet(note(nn), 0.3, 0.5, 11), 0.45 + i * 0.07, 0.2)
    return fade(x, 0.003, 0.14)


def meow():
    x = blank(0.95)
    d = 0.5
    t = tvec(d)
    f0 = _curve(d, [0, 0.25, 0.45, 1], [560, 820, 860, 520]) * (1 + 0.012 * np.sin(TAU * 7 * t))
    f1 = _curve(d, [0, 0.15, 0.5, 1], [400, 700, 1150, 550])
    f2 = _curve(d, [0, 0.15, 0.5, 1], [1500, 2700, 2000, 1000])
    v = _voice(f0, ((f1, 150, 1.0), (f2, 250, 0.6), (3600, 400, 0.2)))
    env = _ar(t, d, 0.07, 0.2, 1.2)
    v = normalize(lowpass(v, 6000) * env, 0.0)
    v += bandpass(noise(d, rng), 1500, 5000) * env * 0.03
    mix_into(x, v, 0.0)
    for at, f in ((0.56, 3100), (0.63, 3700), (0.71, 3300)):
        mix_into(x, bell(f, 0.2, 16.0, ((1, 1.0), (1.52, 0.45), (2.3, 0.2))), at, 0.3)
    return fade(x, 0.004, 0.05)


def dinner_bell():
    x = blank(1.2)
    parts = ((0.5, 0.35), (1, 1.0), (1.004, 0.5), (2.0, 0.55), (2.41, 0.3), (3.0, 0.25), (4.2, 0.12), (5.4, 0.06))
    for at, g_ in ((0.0, 0.9), (0.36, 1.0)):
        mix_into(x, bell(note("A5"), 0.84, 3.2, parts), at, g_)
        cd = 0.03
        tc = tvec(cd)
        mix_into(x, bandpass(noise(cd, rng), 2000, 5000) * perc(tc, 0.0005, 300), at, 0.3)
    return fade(x, 0.001, 0.14)


def sparkle_spray():
    x = blank(1.0)
    pd = 0.09
    tp = tvec(pd)
    for at in (0.0, 0.14):
        mix_into(x, bandpass(noise(pd, rng), 3500, 10000) * _ar(tp, pd, 0.008, 0.05), at, 0.5)
    for i, nn in enumerate(("C7", "E7", "G7", "A7", "C8", "E8")):
        mix_into(x, mallet(note(nn), 0.25, 0.5, 12), 0.3 + i * 0.065, 0.22 + 0.03 * i)
    for _ in range(5):
        mix_into(x, bell(rng.uniform(4500, 7500), 0.12, 25.0, ((1, 1.0), (1.5, 0.3))), rng.uniform(0.3, 0.8), 0.12)
    return fade(x, 0.002, 0.1)


def chicken():
    d = 0.62
    t = tvec(d)
    u = t / d
    f0 = _curve(d, [0, 0.1, 0.3, 0.55, 0.8, 1], [430, 980, 1060, 820, 560, 380])
    f0 = f0 * (1 + 0.02 * np.sin(TAU * 31 * t) * np.clip(u * 2, 0, 1))
    sub = np.sin(TAU * np.cumsum(f0 / 2) / SR)  # subharmonic roughness = the squawk
    v = _voice(f0, ((1100, 300, 1.0), (2500, 500, 0.7), (3800, 600, 0.25))) * (1 + 0.45 * sub)
    v = normalize(v * _ar(t, d, 0.025, 0.3, 1.5), 0.0)
    wheeze = bandpass(noise(d, rng), 1200, 4000) * np.clip((u - 0.35) / 0.3, 0, 1) * np.clip((1 - u) / 0.3, 0, 1) * (1 + 0.5 * sub)
    return fade(lowpass(v + wheeze * 0.2, 6500), 0.003, 0.05)


def dizzy():
    d = 0.85
    t = tvec(d)
    wob = 1 + 0.22 * np.sin(TAU * (11 * t - 3.5 * t**2)) * np.exp(-1.2 * t)
    x = osc(sweep(330, 150, d, 0.8) * wob, (1, 0.35, 0.15)) * perc(t, 0.004, 3.6) * np.clip((d - t) / 0.15, 0, 1)
    return fade(lowpass(x, 3000), 0.002, 0.05)


def locked():
    x = blank(0.32)
    for at, f in ((0.0, 820), (0.13, 690)):
        cd = 0.08
        tc = tvec(cd)
        c = bandpass(noise(cd, rng), 700, 2600) * perc(tc, 0.0008, 120) * 0.7
        c += np.sin(TAU * f * tc) * perc(tc, 0.001, 70) * 0.6 + np.sin(TAU * 1.63 * f * tc) * perc(tc, 0.001, 110) * 0.3
        mix_into(x, c, at)
    for at in (0.05, 0.075, 0.1):
        td = 0.03
        tt = tvec(td)
        mix_into(x, np.sin(TAU * rng.uniform(2000, 3000) * tt) * perc(tt, 0.0005, 200), at, 0.12)
    return fade(x, 0.0005, 0.04)


def ready():
    return bell(note("C7"), 0.55, 7.5, ((1, 1.0), (2.0, 0.3), (3.01, 0.1)))


# ------------------------------------------------------------------ hazards and street unlocks


def vent_hiss():
    """Steam building under a grate: hiss that swells and rises, with a pressure whine."""
    d = 1.0
    t = tvec(d)
    u = t / d
    hiss = bandpass(noise(d, rng), 2500, 9000) * (0.15 + 0.85 * u**1.6)
    whine = osc(sweep(380, 760, d, 1.4), (1, 0.25)) * 0.12 * u**2
    flutter = 1 + 0.25 * np.sin(TAU * (8 + 14 * u) * t)
    return fade((hiss * flutter + whine) * np.clip((d - t) / 0.06, 0, 1), 0.02, 0.03)


def vent_blast():
    """The vent blows: a thump and a broad roar of steam that tails off."""
    d = 0.9
    t = tvec(d)
    roar = bandpass(noise(d, rng), 400, 7000) * perc(t, 0.01, 3.2)
    roar += highpass(noise(d, rng), 5000) * perc(t, 0.004, 5.0) * 0.5
    thump = osc(sweep(120, 55, 0.25, 0.6), (1, 0.4)) * perc(tvec(0.25), 0.002, 18)
    x = roar
    mix_into(x, thump, 0.0, 0.9)
    return fade(x, 0.003, 0.08)


def drop_whistle():
    """Something falling: a descending whistle."""
    d = 0.9
    t = tvec(d)
    f = sweep(2200, 700, d, 1.2)
    x = osc(f, (1, 0.08)) * _ar(t, d, 0.08, 0.06) * (0.6 + 0.4 * t / d)
    air = bandpass(noise(d, rng), 1500, 5000) * 0.12 * t / d
    return fade(lowpass(x + air, 6000), 0.01, 0.03)


def drop_thud():
    """It lands: a heavy thud with a crack and some rubble."""
    x = blank(0.6)
    d = 0.45
    t = tvec(d)
    body = osc(sweep(110, 42, d, 0.5), (1, 0.5, 0.2)) * perc(t, 0.002, 9)
    body += lowpass(noise(d, rng), 700) * perc(t, 0.001, 22) * 1.2
    mix_into(x, body, 0.0)
    cd = 0.05
    mix_into(x, bandpass(noise(cd, rng), 1500, 6000) * perc(tvec(cd), 0.0005, 120), 0.0, 0.5)
    for i in range(6):
        rd = 0.04
        tt = tvec(rd)
        mix_into(x, bandpass(noise(rd, rng), 900, 4000) * perc(tt, 0.0008, 140), 0.08 + i * 0.05 + rng.uniform(0, 0.02), 0.25 * (1 - i / 7))
    return fade(x, 0.0005, 0.06)


def drip():
    """Water starting to come up: three plinks."""
    x = blank(0.55)
    for i, f in enumerate((1250, 1500, 1150)):
        d = 0.12
        t = tvec(d)
        plink = np.sin(TAU * np.cumsum(sweep(f * 0.7, f * 1.6, d, 0.4)) / SR) * perc(t, 0.001, 30)
        mix_into(x, plink, i * 0.16, 0.6)
    return fade(x, 0.001, 0.04)


def splash():
    """The spot floods: a wet slosh."""
    d = 0.6
    t = tvec(d)
    slosh = bandpass(noise(d, rng), 300, 3500) * perc(t, 0.02, 5)
    bubbles = np.zeros_like(t)
    for i in range(8):
        bd = 0.06
        f = rng.uniform(500, 1100)
        b = np.sin(TAU * np.cumsum(sweep(f, f * 1.8, bd, 0.5)) / SR) * perc(tvec(bd), 0.001, 50)
        mix_into(bubbles, b, 0.05 + i * 0.055, 0.25)
    return fade(lowpass(slosh + bubbles, 5000), 0.004, 0.06)


def stunned():
    """Caught: a bonk, then little birdie tweets going round."""
    x = blank(0.9)
    bd = 0.18
    tb = tvec(bd)
    mix_into(x, osc(sweep(520, 180, bd, 0.5), (1, 0.3)) * perc(tb, 0.001, 20), 0.0, 0.8)
    for i in range(5):
        td = 0.08
        tt = tvec(td)
        f = 2600 + 400 * np.sin(i * 1.7)
        tw = np.sin(TAU * np.cumsum(sweep(f, f * 1.35, td, 0.6)) / SR) * _ar(tt, td, 0.01, 0.04)
        mix_into(x, tw, 0.2 + i * 0.12, 0.3)
    return fade(x, 0.0005, 0.05)


def lock_rattle():
    """A padlock shaken on its hasp: metal chinks."""
    x = blank(0.6)
    for i in range(7):
        at = max(0.0, i * 0.075 + rng.uniform(-0.01, 0.01))
        f = rng.uniform(1700, 2600)
        mix_into(x, _clink(f, 0.12, 40, 1.4), at, 0.5 + 0.08 * (i % 2))
    return fade(x, 0.0005, 0.04)


def lock_crack():
    """The padlock gives: a sharp metal crack."""
    d = 0.35
    t = tvec(d)
    x = bandpass(noise(d, rng), 1800, 9000) * perc(t, 0.0003, 70)
    for ratio, amp in ((1, 1.0), (2.76, 0.5), (5.4, 0.25)):
        x += amp * np.sin(TAU * 1300 * ratio * t) * perc(t, 0.0005, 24)
    x += osc(sweep(300, 90, d, 0.6)) * perc(t, 0.001, 25) * 0.6
    return fade(x, 0.0003, 0.05)


def lock_break():
    """It bursts apart: a crash, pieces clattering away, and a shimmer."""
    x = blank(1.2)
    d = 0.4
    t = tvec(d)
    crash = bandpass(noise(d, rng), 900, 9000) * perc(t, 0.0005, 12)
    crash += osc(sweep(180, 60, d, 0.5), (1, 0.4)) * perc(t, 0.001, 14) * 0.8
    mix_into(x, crash, 0.0)
    for i in range(6):
        mix_into(x, _clink(rng.uniform(1400, 3200), 0.16, 34, 1.2), 0.12 + i * 0.09 + rng.uniform(0, 0.03), 0.35 * (1 - i / 8))
    sd = 0.7
    ts = tvec(sd)
    shimmer = np.zeros_like(ts)
    for i, nn in enumerate(("G6", "C7", "E7", "G7")):
        mix_into(shimmer, mallet(note(nn), 0.3, 0.6, 10), i * 0.07, 0.3)
    mix_into(x, shimmer * hann_env(len(ts)) ** 0.3, 0.35, 0.8)
    return fade(x, 0.0005, 0.08)


def unlock():
    """A new street opens: a bright rising brass fanfare."""
    x = blank(1.35)
    for i, (nn, at, d) in enumerate((("G4", 0.0, 0.16), ("C5", 0.15, 0.16), ("E5", 0.3, 0.16), ("G5", 0.45, 0.8))):
        low = nn[:-1] + str(int(nn[-1]) - 1)
        mix_into(x, _brass(nn, d, 1.0), at, 0.7 if i < 3 else 0.9)
        mix_into(x, _brass(low, d, 1.0), at, 0.3)
    for i, nn in enumerate(("C7", "E7", "G7", "C8")):
        mix_into(x, mallet(note(nn), 0.25, 0.6, 12), 0.5 + i * 0.06, 0.25)
    return fade(x, 0.002, 0.1)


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
    # second batch
    ("crate", crate, False, 0.45),
    ("plate_pick", plate_pick, False, 0.4),
    ("plate_stack", plate_stack, False, 0.4),
    ("plate_back", plate_back, False, 0.35),
    ("chop2", chop2, False, 0.55),
    ("chop3", chop3, False, 0.55),
    ("sear", sear, False, 0.4),
    ("plop", plop, False, 0.4),
    ("fire_start", fire_start, False, 0.5),
    ("fire_loop", fire_loop, True, 0.25),
    ("spray", spray, False, 0.35),
    ("fire_out", fire_out, False, 0.55),
    ("portal", portal, False, 0.45),
    ("shuffle", shuffle, False, 0.55),
    ("slide", slide, False, 0.3),
    ("boost", boost, False, 0.5),
    ("bridge", bridge, False, 0.45),
    ("lights_off", lights_off, False, 0.3),
    ("lights_on", lights_on, False, 0.4),
    ("window", window, False, 0.4),
    ("coin", coin, False, 0.45),
    ("purchase", purchase, False, 0.55),
    ("ui_open", ui_open, False, 0.35),
    ("ui_close", ui_close, False, 0.3),
    ("ui_toggle", ui_toggle, False, 0.3),
    ("queue_join", queue_join, False, 0.4),
    ("queue_leave", queue_leave, False, 0.35),
    ("launch", launch, False, 0.5),
    ("tip", tip, False, 0.5),
    ("new_best", new_best, False, 0.6),
    ("meow", meow, False, 0.5),
    ("dinner_bell", dinner_bell, False, 0.55),
    ("sparkle_spray", sparkle_spray, False, 0.5),
    ("chicken", chicken, False, 0.4),
    ("dizzy", dizzy, False, 0.45),
    ("locked", locked, False, 0.35),
    ("ready", ready, False, 0.35),
    ("vent_hiss", vent_hiss, False, 0.35),
    ("vent_blast", vent_blast, False, 0.45),
    ("drop_whistle", drop_whistle, False, 0.22),
    ("drop_thud", drop_thud, False, 0.55),
    ("drip", drip, False, 0.35),
    ("splash", splash, False, 0.4),
    ("stunned", stunned, False, 0.45),
    ("lock_rattle", lock_rattle, False, 0.45),
    ("lock_crack", lock_crack, False, 0.5),
    ("lock_break", lock_break, False, 0.55),
    ("unlock", unlock, False, 0.55),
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
