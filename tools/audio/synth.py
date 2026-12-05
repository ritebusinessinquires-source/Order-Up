"""Tiny synthesis toolkit shared by sfx.py and music.py (numpy + scipy only)."""

from __future__ import annotations

import numpy as np
from scipy.signal import butter, fftconvolve, sosfilt, sosfiltfilt

SR = 44100
TAU = 2 * np.pi


def tvec(dur: float) -> np.ndarray:
    return np.arange(int(round(dur * SR))) / SR


def db(x: float) -> float:
    return 10 ** (x / 20)


def note(name: str) -> float:
    """'A4' -> 440.0, supports sharps (#) and flats (b)."""
    semis = {"C": -9, "D": -7, "E": -5, "F": -4, "G": -2, "A": 0, "B": 2}
    letter, rest = name[0], name[1:]
    acc = 0
    while rest and rest[0] in "#b":
        acc += 1 if rest[0] == "#" else -1
        rest = rest[1:]
    return 440.0 * 2 ** ((semis[letter] + acc + 12 * (int(rest) - 4)) / 12)


# ----------------------------------------------------------------- envelopes


def fade(x: np.ndarray, fin: float = 0.003, fout: float = 0.008) -> np.ndarray:
    x = x.copy()
    a = min(int(fin * SR), len(x) // 2)
    b = min(int(fout * SR), len(x) // 2)
    if a > 0:
        x[:a] *= np.sin(np.linspace(0, np.pi / 2, a)) ** 2
    if b > 0:
        x[-b:] *= np.cos(np.linspace(0, np.pi / 2, b)) ** 2
    return x


def perc(t: np.ndarray, attack: float, decay_rate: float) -> np.ndarray:
    """Smooth attack then exponential decay (rate in 1/s)."""
    a = np.clip(t / max(attack, 1e-5), 0, 1)
    return np.sin(a * np.pi / 2) ** 2 * np.exp(-np.maximum(t - attack, 0) * decay_rate)


def hann_env(n: int) -> np.ndarray:
    return np.sin(np.linspace(0, np.pi, n)) ** 2


# ----------------------------------------------------------------- oscillators


def sweep(f0: float, f1: float, dur: float, curve: float = 1.0) -> np.ndarray:
    """Instantaneous frequency going f0 -> f1 (exponential interpolation, curve shapes time)."""
    t = tvec(dur)
    u = (t / max(dur, 1e-9)) ** curve
    return f0 * (f1 / f0) ** u


def osc(freq, harmonics=(1.0,), phase: float = 0.0) -> np.ndarray:
    """Additive oscillator. freq is an array of instantaneous frequency (Hz)."""
    ph = TAU * np.cumsum(freq) / SR + phase
    out = np.zeros_like(ph)
    for i, amp in enumerate(harmonics, start=1):
        if amp:
            out += amp * np.sin(i * ph)
    return out


def const(f: float, dur: float) -> np.ndarray:
    return np.full(int(round(dur * SR)), float(f))


def noise(dur: float, rng: np.random.Generator) -> np.ndarray:
    return rng.standard_normal(int(round(dur * SR)))


# ----------------------------------------------------------------- filters


def lowpass(x, fc, order=2):
    return sosfilt(butter(order, min(fc, SR * 0.49), "lowpass", fs=SR, output="sos"), x)


def highpass(x, fc, order=2):
    return sosfilt(butter(order, fc, "highpass", fs=SR, output="sos"), x)


def bandpass(x, lo, hi, order=2):
    return sosfilt(butter(order, [lo, min(hi, SR * 0.49)], "bandpass", fs=SR, output="sos"), x)


def lowpass_zero(x, fc, order=2):
    return sosfiltfilt(butter(order, min(fc, SR * 0.49), "lowpass", fs=SR, output="sos"), x)


# ----------------------------------------------------------------- voices


def mallet(freq: float, dur: float, bright: float = 1.0, decay: float = 7.0) -> np.ndarray:
    """Marimba/glockenspiel-like tone: fundamental + 4x and 10x partials that die fast."""
    t = tvec(dur)
    f = const(freq, dur)
    body = np.sin(TAU * np.cumsum(f) / SR) * perc(t, 0.002, decay)
    p4 = np.sin(4 * TAU * np.cumsum(f) / SR) * perc(t, 0.001, decay * 3.2) * 0.32 * bright
    p10 = np.sin(10.02 * TAU * np.cumsum(f) / SR) * perc(t, 0.001, decay * 7.0) * 0.12 * bright
    if freq * 10 > SR * 0.45:
        p10 *= 0
    return fade(body + p4 + p10, 0.001, 0.01)


def bell(freq: float, dur: float, decay: float = 5.0, partials=((1, 1.0), (2.0, 0.5), (2.76, 0.42), (5.4, 0.25), (8.93, 0.12))) -> np.ndarray:
    """Inharmonic struck-metal bell (service bell / timer ding)."""
    t = tvec(dur)
    out = np.zeros_like(t)
    for ratio, amp in partials:
        fr = freq * ratio
        if fr > SR * 0.45:
            continue
        out += amp * np.sin(TAU * fr * t) * perc(t, 0.0015, decay * (0.7 + 0.45 * ratio))
    return fade(out, 0.001, 0.02)


_pluck_cache: dict = {}


def pluck(freq: float, dur: float, damp: float = 0.996, bright: float = 0.5, seed: int = 1) -> np.ndarray:
    """Karplus-Strong plucked string, vectorised one period at a time and retuned exactly."""
    key = (round(freq, 3), round(dur, 4), damp, bright, seed)
    if key in _pluck_cache:
        return _pluck_cache[key]
    rng = np.random.default_rng(seed + int(freq))
    n_period = max(2, int(SR / freq))
    true_f = SR / (n_period + 0.5)  # two-point average adds half a sample of delay
    n = int(dur * SR * freq / true_f) + n_period * 2
    buf = rng.uniform(-1, 1, n_period)
    # soften the excitation so the pluck is nylon-like rather than metallic
    buf = bright * buf + (1 - bright) * np.convolve(buf, np.ones(5) / 5, mode="same")
    buf -= buf.mean()
    out = np.empty(n)
    out[:n_period] = buf
    pos = n_period
    prev = buf
    while pos < n:
        nxt = 0.5 * (prev + np.roll(prev, 1)) * damp
        nxt[0] = 0.5 * (prev[0] + prev[-1]) * damp
        m = min(n_period, n - pos)
        out[pos : pos + m] = nxt[:m]
        prev = nxt
        pos += m
    # retune to the requested pitch by resampling
    ratio = freq / true_f
    idx = np.arange(int(dur * SR)) * ratio
    idx = idx[idx < n - 1]
    res = np.interp(idx, np.arange(n), out)
    res = fade(res, 0.001, 0.03)
    _pluck_cache[key] = res
    return res


# ----------------------------------------------------------------- utilities


def normalize(x: np.ndarray, peak_db: float = -3.0) -> np.ndarray:
    m = np.max(np.abs(x))
    return x if m == 0 else x * (db(peak_db) / m)


def mix_into(dst: np.ndarray, src: np.ndarray, at: float, gain: float = 1.0) -> None:
    i = int(round(at * SR))
    if i >= len(dst):
        return
    n = min(len(src), len(dst) - i)
    dst[i : i + n] += src[:n] * gain


def seamless(x: np.ndarray, xfade: float) -> np.ndarray:
    """Turn a (dur + xfade) long texture into a dur long seamless loop by
    equal-power crossfading its tail into its head."""
    k = int(xfade * SR)
    body = x[:-k].copy()
    tail = x[-k:]
    u = np.linspace(0, np.pi / 2, k)
    body[:k] = body[:k] * np.sin(u) + tail * np.cos(u)
    return body


def reverb_ir(dur: float, rng: np.random.Generator, hp: float = 300.0, lp: float = 6000.0) -> np.ndarray:
    t = tvec(dur)
    ir = rng.standard_normal(len(t)) * np.exp(-t * (6.9 / dur))
    ir = lowpass(highpass(ir, hp), lp)
    ir[: int(0.004 * SR)] *= np.linspace(0, 1, int(0.004 * SR))
    return ir / np.sqrt(np.sum(ir**2))


def convolve(x: np.ndarray, ir: np.ndarray) -> np.ndarray:
    return fftconvolve(x, ir)[: len(x) + len(ir) - 1]
