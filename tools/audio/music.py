"""Composes and renders the Order Up! music: one seamless loop per kind of place,
packed into a single sprite file the client plays by region.

Usage: python3 tools/audio/music.py
Writes assets/audio/music.ogg (stereo, 44.1 kHz) and assets/audio/music.json
(track name -> start/end of its loop in the file, in seconds).

The default kitchen tune is written out in this file; the other places' tunes
are in tunes.py. Every loop is mastered to the same loudness, then laid into the
sprite with a little of its own end before it and its own start after it (so the
codec and a slightly early or late loop jump both see continuous music) and
silence between tracks.

"Short Order Shuffle" - C major, 128 BPM, 24 bars of 4/4 (exactly 45.0 s),
form A (8) - A' (8) - B (8). The last bar sits on G (V) so the loop falls back
onto the opening C. Every note is written out below; the script asserts that
all melody notes are in the C major scale and that the notes on beats 1 and 3
are chord tones, then checks the rendered loop for clipping, loop-point
continuity and spectral balance.
"""

from __future__ import annotations

import json
import os
import sys
from multiprocessing import Pool

import numpy as np
import soundfile as sf

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from synth import (  # noqa: E402
    SR, TAU, bandpass, const, convolve, db, fade, highpass, lowpass, mallet, noise, note, osc, perc, pluck, reverb_ir,
    sweep, tvec,
)
import tunes  # noqa: E402

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
OUT_DIR = os.path.join(ROOT, "assets", "audio")

BPM = 128
BEAT = 60.0 / BPM
EIGHTH = BEAT / 2
BAR = BEAT * 4
BARS = 24
LENGTH = BAR * BARS  # 45.0 s
SWING = 0.10  # off-beat eighths arrive this fraction of an eighth late
TAIL = 3.0

rng = np.random.default_rng(128)

# ------------------------------------------------------------------ the score

CHORD_TONES = {
    "C": ("C", "E", "G"),
    "Am": ("A", "C", "E"),
    "F": ("F", "A", "C"),
    "G": ("G", "B", "D"),
    "Em": ("E", "G", "B"),
    "Dm": ("D", "F", "A"),
}
SCALE = ("C", "D", "E", "F", "G", "A", "B")

# ukulele-range voicings, low to high
VOICING = {
    "C": ("G4", "C5", "E5"),
    "Am": ("A4", "C5", "E5"),
    "F": ("A4", "C5", "F5"),
    "G": ("G4", "B4", "D5"),
    "Em": ("G4", "B4", "E5"),
    "Dm": ("A4", "D5", "F5"),
}
BASS_ROOT = {"C": "C3", "Am": "A2", "F": "F2", "G": "G2", "Em": "E2", "Dm": "D3"}

# one entry per bar; a tuple means two chords, half a bar each
PROGRESSION = [
    "C", "Am", "F", "G", "C", "Am", "Dm", "G",  # A
    "C", "Am", "F", "G", "Em", "Am", ("Dm", "G"), "C",  # A'
    "F", "G", "Em", "Am", "F", "G", "C", "G",  # B
]

# melody: per bar a list of (slot 0-7 in eighths, length in eighths, pitch)
M_C = [(0, 1, "E5"), (1, 1, "G5"), (2, 2, "C6"), (4, 1, "G5"), (5, 1, "E5"), (6, 2, "G5")]
M_AM = [(0, 3, "A5"), (3, 1, "G5"), (4, 2, "E5"), (6, 2, "C5")]
M_F = [(0, 1, "F5"), (1, 1, "A5"), (2, 2, "C6"), (4, 1, "A5"), (5, 1, "F5"), (6, 2, "A5")]
M_B_F = [(0, 2, "C6"), (2, 1, "A5"), (3, 1, "C6"), (4, 2, "F6"), (6, 2, "C6")]
MELODY = [
    # A
    M_C,
    M_AM,
    M_F,
    [(0, 3, "G5"), (3, 1, "B5"), (4, 4, "D6")],
    M_C,
    [(0, 3, "A5"), (3, 1, "C6"), (4, 2, "E6"), (6, 1, "D6"), (7, 1, "C6")],
    [(0, 1, "D6"), (1, 1, "C6"), (2, 2, "A5"), (4, 1, "F5"), (5, 1, "A5"), (6, 2, "D5")],
    [(0, 1, "G5"), (1, 1, "A5"), (2, 2, "B5"), (4, 3, "D6"), (7, 1, "B5")],
    # A'
    M_C,
    M_AM,
    M_F,
    [(0, 3, "G5"), (3, 1, "B5"), (4, 2, "D6"), (6, 2, "B5")],
    [(0, 3, "E6"), (3, 1, "D6"), (4, 2, "B5"), (6, 2, "G5")],
    [(0, 1, "A5"), (1, 1, "B5"), (2, 2, "C6"), (4, 2, "E6"), (6, 2, "C6")],
    [(0, 1, "D6"), (1, 1, "F6"), (2, 2, "D6"), (4, 1, "B5"), (5, 1, "D6"), (6, 2, "G5")],
    [(0, 4, "C6"), (6, 1, "G5"), (7, 1, "A5")],
    # B
    M_B_F,
    [(0, 2, "D6"), (2, 1, "B5"), (3, 1, "D6"), (4, 2, "G6"), (6, 2, "D6")],
    [(0, 1, "E6"), (1, 1, "D6"), (2, 2, "B5"), (4, 1, "G5"), (5, 1, "B5"), (6, 2, "E6")],
    [(0, 3, "C6"), (3, 1, "B5"), (4, 4, "A5")],
    M_B_F,
    [(0, 2, "D6"), (2, 1, "B5"), (3, 1, "D6"), (4, 3, "G6"), (7, 1, "F6")],
    [(0, 1, "E6"), (1, 1, "G6"), (2, 1, "E6"), (3, 1, "C6"), (4, 2, "E6"), (6, 2, "C6")],
    [(0, 2, "D6"), (2, 2, "B5"), (4, 2, "G5"), (6, 1, "B5"), (7, 1, "D6")],
]


def chord_at(bar: int, slot: int) -> str:
    c = PROGRESSION[bar]
    if isinstance(c, tuple):
        return c[0] if slot < 4 else c[1]
    return c


def check_score() -> None:
    assert len(PROGRESSION) == BARS and len(MELODY) == BARS
    for b, notes in enumerate(MELODY):
        used = 0
        for slot, length, pitch in notes:
            pc = pitch[:-1]
            assert pc in SCALE, f"bar {b + 1}: {pitch} is outside C major"
            assert slot >= used, f"bar {b + 1}: overlapping melody notes"
            assert slot + length <= 8, f"bar {b + 1}: note runs past the bar"
            used = slot + length
            if slot in (0, 4):
                assert pc in CHORD_TONES[chord_at(b, slot)], f"bar {b + 1} slot {slot}: {pitch} is not a tone of {chord_at(b, slot)}"
    for name, voicing in VOICING.items():
        for p in voicing:
            assert p[:-1] in CHORD_TONES[name], f"voicing {name}: {p}"
        assert BASS_ROOT[name][:-1] == CHORD_TONES[name][0]
    print("score check: all melody notes in C major; beats 1 and 3 are chord tones; voicings and bass roots match chords")


# ------------------------------------------------------------------ timing + mixing


def when(bar: int, slot: float) -> float:
    t = bar * BAR + slot * EIGHTH
    if int(slot) == slot and int(slot) % 2 == 1:
        t += SWING * EIGHTH
    return t


class Mix:
    def __init__(self) -> None:
        n = int(round((LENGTH + TAIL) * SR))
        self.dry = np.zeros((n, 2))
        self.send = np.zeros(n)
        self.energy: dict[str, float] = {}

    def add(self, x: np.ndarray, at: float, gain: float = 1.0, pan: float = 0.0, send: float = 0.0, group: str = "misc") -> None:
        i = int(round(at * SR))
        n = min(len(x), len(self.dry) - i)
        if n <= 0:
            return
        self.energy[group] = self.energy.get(group, 0.0) + float(np.sum((x[:n] * gain) ** 2))
        ang = (pan + 1) * np.pi / 4
        self.dry[i : i + n, 0] += x[:n] * gain * np.cos(ang) * np.sqrt(2)
        self.dry[i : i + n, 1] += x[:n] * gain * np.sin(ang) * np.sqrt(2)
        if send:
            self.send[i : i + n] += x[:n] * gain * send


# ------------------------------------------------------------------ instruments


def bass_note(freq: float, dur: float) -> np.ndarray:
    t = tvec(dur + 0.08)
    f = const(freq, dur + 0.08) * (1 + 0.5 * np.exp(-t * 90))  # tiny pitch thump at the attack
    x = osc(f, (1, 0.6, 0.32, 0.16, 0.08)) * perc(t, 0.004, 3.4) * np.clip((dur + 0.08 - t) / 0.07, 0, 1)
    return fade(lowpass(x, 1100), 0.002, 0.02)


def flute(freq: float, dur: float) -> np.ndarray:
    d = dur + 0.06
    t = tvec(d)
    f = const(freq, d) * (1 + 0.004 * np.sin(TAU * 5.2 * t) * np.clip(t / 0.15, 0, 1))
    env = np.sin(np.clip(t / 0.03, 0, 1) * np.pi / 2) ** 2 * np.clip((d - t) / 0.06, 0, 1) * (0.75 + 0.25 * np.exp(-t * 5))
    return osc(f, (1, 0.18, 0.06)) * env


def pad(freqs, dur: float) -> np.ndarray:
    d = dur + 0.25
    t = tvec(d)
    x = np.zeros_like(t)
    for fr in freqs:
        for det in (-0.25, 0.25):
            x += osc(const(fr * (1 + det / 100), d), (1, 0.3, 0.1), phase=rng.uniform(0, TAU))
    env = np.sin(np.clip(t / 0.12, 0, 1) * np.pi / 2) ** 2 * np.clip((d - t) / 0.25, 0, 1)
    return lowpass(x, 2400) * env / len(freqs)


def kick() -> np.ndarray:
    d = 0.22
    t = tvec(d)
    x = osc(sweep(150, 58, d, 0.45)) * perc(t, 0.002, 21)
    x += lowpass(noise(d, rng), 2500) * perc(t, 0.0005, 220) * 0.25
    return fade(x, 0.001, 0.03)


def clap() -> np.ndarray:
    d = 0.16
    x = np.zeros(int(d * SR))
    for at, g_ in ((0.0, 0.7), (0.011, 0.8), (0.023, 1.0)):
        bd = d - at
        t = tvec(bd)
        b = bandpass(noise(bd, rng), 900, 3200) * perc(t, 0.001, 55 if at < 0.02 else 26)
        i = int(at * SR)
        x[i : i + len(b)] += b[: len(x) - i] * g_
    return fade(x, 0.001, 0.03)


def shaker(accent: bool) -> np.ndarray:
    d = 0.09 if accent else 0.06
    t = tvec(d)
    x = highpass(noise(d, rng), 5500) * perc(t, 0.006 if accent else 0.004, 55 if accent else 85)
    return fade(lowpass(x, 12000), 0.002, 0.02)


def woodblock(freq: float) -> np.ndarray:
    d = 0.1
    t = tvec(d)
    x = np.sin(TAU * freq * t) * perc(t, 0.001, 55) + np.sin(TAU * freq * 2.71 * t) * perc(t, 0.001, 90) * 0.3
    return fade(x, 0.0005, 0.02)


def pot_tink(freq: float) -> np.ndarray:
    d = 0.22
    t = tvec(d)
    x = np.zeros_like(t)
    for ratio, amp, dec in ((1, 1.0, 22), (2.41, 0.5, 30), (3.87, 0.3, 42)):
        x += amp * np.sin(TAU * freq * ratio * t) * perc(t, 0.001, dec)
    return fade(x, 0.0005, 0.03)


def highpass_loop(x: np.ndarray, fc: float = 50.0) -> np.ndarray:
    """High-pass a loop without breaking the seam: filter three laps and keep the middle one."""
    y = highpass(np.concatenate([x, x, x]), fc)
    return y[len(x) : 2 * len(x)]


# ------------------------------------------------------------------ arrangement


def render() -> np.ndarray:
    mix = Mix()
    k, c = kick(), clap()

    for bar in range(BARS):
        section = "A" if bar < 8 else ("A2" if bar < 16 else "B")
        in_b = section == "B"

        # --- bass: root, octave pop, fifth, octave pop
        halves = [(0, chord_at(bar, 0)), (4, chord_at(bar, 4))]
        split = halves[0][1] != halves[1][1]
        if split:
            pattern = [(0, 1.6, halves[0][1], 1.0), (3, 0.8, halves[0][1], 2.0), (4, 1.6, halves[1][1], 1.0), (6, 0.9, halves[1][1], 2.0)]
        else:
            ch = halves[0][1]
            root = note(BASS_ROOT[ch])
            fifth = 1.5 if root < 100 else 0.75
            pattern = [(0, 1.6, ch, 1.0), (3, 0.8, ch, 2.0), (4, 1.6, ch, fifth), (6, 0.9, ch, 2.0)]
            if bar % 4 == 3:
                pattern.append((7, 0.8, ch, 1.0))
        for slot, length, ch, mult in pattern:
            mix.add(bass_note(note(BASS_ROOT[ch]) * mult, length * EIGHTH), when(bar, slot), 0.22 if mult != 2.0 else 0.175, group="bass")

        # --- ukulele: off-beat upstrokes, ghosted downstrokes on beats 2 and 4
        for slot in range(8):
            ch = chord_at(bar, slot)
            voicing = VOICING[ch]
            if slot % 2 == 1:
                order, gain = voicing[::-1], 0.4 * rng.uniform(0.9, 1.05)
            elif slot in (2, 6):
                order, gain = voicing, 0.17
            else:
                continue
            for i, p in enumerate(order):
                mix.add(pluck(note(p), 0.42, 0.9945, 0.45, seed=i + 1), when(bar, slot) + i * 0.011, gain, -0.38, send=0.5, group="uke")

        # --- pad: soft held triad, a little fuller in the B section
        for start, ch in halves if split else [(0, halves[0][1])]:
            dur = (4 if split else 8) * EIGHTH
            mix.add(pad([note(p) / 2 for p in VOICING[ch]], dur), when(bar, start), 0.07 if in_b else 0.045, 0.0, send=0.6, group="pad")

        # --- melody: mallet lead with a quiet flute shadow an octave below for legato
        for slot, length, p in MELODY[bar]:
            dur = length * EIGHTH
            vel = (1.0 if slot in (0, 4) else 0.86) * rng.uniform(0.94, 1.04)
            mix.add(mallet(note(p), min(dur + 0.25, 0.9), 0.9, 6.5), when(bar, slot), 0.34 * vel, 0.12, send=0.7, group="melody")
            mix.add(flute(note(p) / 2, dur * 0.92), when(bar, slot), 0.07 * vel, 0.12, send=0.5, group="melody")
            if in_b:
                mix.add(mallet(note(p) * 2, 0.3, 0.5, 14), when(bar, slot), 0.06 * vel, 0.3, send=0.8, group="melody")

        # --- drums
        for slot in (0, 4):
            mix.add(k, when(bar, slot), 0.4, group="kick")
        if bar % 4 == 3:
            mix.add(k, when(bar, 7), 0.24, group="kick")
        for slot in (2, 6):
            mix.add(c, when(bar, slot), 0.4, 0.18, send=0.4, group="clap")
        for slot in range(8):
            accent = slot % 2 == 1
            mix.add(shaker(accent), when(bar, slot), 0.2 if accent else 0.11, 0.42, group="shaker")
        if in_b:
            for slot, fr in ((3, 1480.0), (7, 1175.0)):
                mix.add(pot_tink(fr), when(bar, slot), 0.1, -0.5 if slot == 3 else 0.5, send=0.6, group="perc")
        if bar % 8 == 7:  # end-of-phrase woodblock run
            for i, fr in enumerate((880.0, 990.0, 1175.0, 1320.0)):
                mix.add(woodblock(fr), bar * BAR + (6 + i * 0.5) * EIGHTH, 0.2, -0.2 + i * 0.13, send=0.5, group="perc")

    # --- room reverb on the send bus
    wet_l = convolve(mix.send, reverb_ir(0.9, np.random.default_rng(1)))
    wet_r = convolve(mix.send, reverb_ir(0.9, np.random.default_rng(2)))
    out = mix.dry.copy()
    n = len(out)
    out[:, 0] += wet_l[:n] * 0.16
    out[:, 1] += wet_r[:n] * 0.16

    # --- fold the tail back onto the head so decays ring across the loop point
    L = int(round(LENGTH * SR))
    tail = out[L:]
    out = out[:L].copy()
    out[: len(tail)] += tail

    tot = sum(mix.energy.values())
    print("stem energy share: " + "  ".join(f"{g_} {100 * e / tot:.1f}%" for g_, e in sorted(mix.energy.items(), key=lambda kv: -kv[1])))

    # --- gentle master: rumble filter, soft saturation, then -1 dBFS peak
    out[:, 0] = highpass_loop(out[:, 0])
    out[:, 1] = highpass_loop(out[:, 1])
    out = out / np.max(np.abs(out))
    drive = 1.25
    out = np.tanh(out * drive) / np.tanh(drive)
    out *= db(-1.0) / np.max(np.abs(out))
    return out


# ------------------------------------------------------------------ checks + output


def analyse(x: np.ndarray, label: str, bar: float = BAR, bars: int = BARS) -> dict:
    mono = x.mean(axis=1)
    peak = float(np.max(np.abs(x)))
    rms = float(np.sqrt(np.mean(x**2)))
    print(f"[{label}] length {len(x) / SR:.4f}s  peak {20 * np.log10(peak):.2f} dBFS  rms {20 * np.log10(rms):.2f} dBFS  clipped samples {int(np.sum(np.abs(x) >= 0.999))}")
    # loop point: compare the wrap-around step with ordinary sample-to-sample steps
    steps = np.abs(np.diff(mono))
    wrap = abs(mono[0] - mono[-1])
    print(f"[{label}] loop-point step {wrap:.5f} vs median step {np.median(steps):.5f}, 99.9th pct {np.quantile(steps, 0.999):.5f}")
    # a 20 ms window straddling the loop point should be as smooth as the interior
    k = int(0.01 * SR)
    seam = np.concatenate([mono[-k:], mono[:k]])
    hf = np.abs(np.diff(seam, 2)).max()
    hf_ref = np.quantile(np.abs(np.diff(mono, 2)), 0.9999)
    print(f"[{label}] loop-point 2nd-difference max {hf:.5f} vs interior 99.99th pct {hf_ref:.5f}")
    spec = np.abs(np.fft.rfft(mono)) ** 2
    fr = np.fft.rfftfreq(len(mono), 1 / SR)
    total = spec.sum()
    bands = [(20, 120), (120, 400), (400, 1500), (1500, 5000), (5000, 20000)]
    print(f"[{label}] spectrum: " + "  ".join(f"{lo}-{hi}Hz {100 * spec[(fr >= lo) & (fr < hi)].sum() / total:.1f}%" for lo, hi in bands))
    # per-bar loudness, to confirm no section is wildly louder
    lv = [20 * np.log10(np.sqrt(np.mean(mono[int(i * bar * SR) : int((i + 1) * bar * SR)] ** 2)) + 1e-9) for i in range(bars)]
    print(f"[{label}] per-bar rms dB: " + " ".join(f"{v:.1f}" for v in lv))
    return {
        "peak": 20 * np.log10(peak),
        "rms": 20 * np.log10(rms),
        "lufs": loudness(x),
        "clipped": int(np.sum(np.abs(x) >= 0.999)),
        "seam": wrap,
        "seam_ref": float(np.quantile(steps, 0.999)),
        "seam2": float(hf),
        "seam2_ref": float(hf_ref),
        "bar_spread": max(lv) - min(lv),
        "bands": [100 * spec[(fr >= lo) & (fr < hi)].sum() / total for lo, hi in bands],
    }


def loudness(x: np.ndarray) -> float:
    """Approximate integrated loudness (K-weighting as in ITU-R BS.1770, no gating), in LUFS."""
    total = 0.0
    for ch in range(x.shape[1]):
        # high shelf (+4 dB above ~1.5 kHz) then the 38 Hz high-pass, applied in the frequency domain
        spec = np.fft.rfft(x[:, ch])
        f = np.fft.rfftfreq(len(x), 1 / SR)
        shelf = 1 + (db(4.0) - 1) * (f**2 / (f**2 + 1500.0**2))
        hp = f**2 / (f**2 + 38.0**2)
        total += float(np.sum(np.abs(spec * shelf * hp) ** 2)) * 2 / len(x) ** 2
    return -0.691 + 10 * np.log10(total + 1e-12)


def master(raw: np.ndarray, target: float, ceiling: float = -1.0) -> tuple[np.ndarray, float]:
    """Rumble filter, then soft saturation chosen so the loop lands on the target loudness
    with its peak at or under `ceiling` dBFS. Returns the loop and the drive used. A loop
    that would need more than MAX_DRIVE stays a little quiet instead: its playback volume in
    the manifest makes up the difference."""
    x = np.stack([highpass_loop(raw[:, 0]), highpass_loop(raw[:, 1])], axis=1)
    x = x / np.max(np.abs(x))

    def shaped(drive: float) -> np.ndarray:
        return np.tanh(x * drive) / np.tanh(drive) * db(ceiling)

    lo, hi = 0.05, MAX_DRIVE
    if loudness(shaped(lo)) >= target:  # already loud enough: just turn it down
        y = shaped(lo)
        return y * db(target - loudness(y)), lo
    if loudness(shaped(hi)) <= target:
        return shaped(hi), hi
    for _ in range(18):
        mid = (lo + hi) / 2
        if loudness(shaped(mid)) < target:
            lo = mid
        else:
            hi = mid
    return shaped(hi), hi


def render_tune(name: str) -> dict:
    song = tunes.TUNES[name]()
    return {
        "name": name,
        "raw": song.finish(),
        "title": song.title,
        "bpm": song.bpm,
        "key": song.key,
        "bars": song.bars,
        "bar": song.bar,
        "shares": song.shares(),
        "chord_tones": song.chord_tone_share,
    }


MAX_DRIVE = 2.0
GAP = 0.5  # silence between tracks
ROLL = 0.25  # each loop's own end before it / start after it
VOLUME = 0.3
QUALITY = 0.5  # libsndfile compression level (lower is bigger and better)
MAX_SECONDS = 400.0  # Roblox takes audio up to 7 minutes and 20 MB
MAX_BYTES = 20 * 1024 * 1024


def lay_out(tracks: list[dict]) -> tuple[np.ndarray, dict]:
    """Concatenate the loops: silence, the loop's last moments, the loop, its first moments."""
    roll, gap = int(ROLL * SR), int(GAP * SR)
    ramp = int(0.05 * SR)
    parts, pos, regions = [], 0, {}
    for t in tracks:
        x = t["audio"]
        pre = x[-roll:].copy()
        pre[:ramp] *= (np.sin(np.linspace(0, np.pi / 2, ramp)) ** 2)[:, None]
        post = x[:roll].copy()
        post[-ramp:] *= (np.cos(np.linspace(0, np.pi / 2, ramp)) ** 2)[:, None]
        parts += [np.zeros((gap, 2)), pre, x, post]
        start = pos + gap + roll
        t["a"], t["b"] = start, start + len(x)
        regions[t["name"]] = {
            "title": t["title"],
            "start": round(t["a"] / SR, 5),
            "end": round(t["b"] / SR, 5),
            "volume": VOLUME,
            "bpm": t["bpm"],
            "key": t["key"],
            "bars": t["bars"],
        }
        pos = start + len(x) + roll
    parts.append(np.zeros((gap, 2)))
    out = np.concatenate(parts)
    assert len(out) / SR < MAX_SECONDS, f"sprite is {len(out) / SR:.1f}s"
    return out, regions


def encode(out: np.ndarray) -> tuple[np.ndarray, int]:
    os.makedirs(OUT_DIR, exist_ok=True)
    path = os.path.join(OUT_DIR, "music.ogg")
    with sf.SoundFile(path, "w", samplerate=SR, channels=2, format="OGG", subtype="VORBIS", compression_level=QUALITY) as fh:
        for i in range(0, len(out), SR):  # chunked writes avoid a libsndfile vorbis crash on long buffers
            fh.write(out[i : i + SR].astype(np.float32))
    size = os.path.getsize(path)
    assert size < MAX_BYTES
    dec, sr2 = sf.read(path)
    assert sr2 == SR and len(dec) == len(out), "the codec changed the length: regions would drift"
    return dec, size


def main() -> None:
    check_score()
    kitchen = render()
    target = loudness(kitchen)
    print(f"kitchen loudness {target:.2f} LUFS (the target for every other track)")
    tracks = [{"name": "kitchen", "audio": kitchen, "title": "Short Order Shuffle", "bpm": BPM, "key": "C major", "bars": BARS, "bar": BAR, "drive": 1.25}]
    with Pool() as pool:
        rendered = pool.map(render_tune, list(tunes.TUNES))
    for r in rendered:
        r["ceiling"] = -1.5
        r["audio"], r["drive"] = master(r["raw"], target, r["ceiling"])
        print(f"[{r['name']}] \"{r['title']}\" {r['key']}, {r['bpm']} BPM, {r['bars']} bars: drive {r['drive']:.2f}, strong beats on chord tones {100 * r['chord_tones']:.0f}%")
        print(f"[{r['name']}] stem energy share: {r['shares']}")
        tracks.append(r)

    # --- lay the loops into one file; a lossy codec can overshoot on sharp attacks, so any
    # track whose decoded peak gets too close to full scale is mastered again with more headroom
    for attempt in range(4):
        out, regions = lay_out(tracks)
        dec, size = encode(out)
        hot = [t for t in tracks if "raw" in t and np.max(np.abs(dec[t["a"] : t["b"]])) > db(-0.3)]
        if not hot:
            break
        for t in hot:
            over = 20 * np.log10(np.max(np.abs(dec[t["a"] : t["b"]]))) - t["ceiling"]
            t["ceiling"] = -0.5 - over
            t["audio"], t["drive"] = master(t["raw"], target, t["ceiling"])
            print(f"[{t['name']}] decoded peak overshoots by {over:.2f} dB: mastered again with a {t['ceiling']:.2f} dBFS ceiling, drive {t['drive']:.2f}")
    path = os.path.join(OUT_DIR, "music.ogg")
    roll, gap = int(ROLL * SR), int(GAP * SR)
    print(f"wrote {path}: {len(out) / SR:.2f}s, {size / 1024:.0f} KB, decoded {len(dec)} samples (source {len(out)})")

    # --- check what the player will hear: every region of the decoded file
    rows = []
    for t in tracks:
        stats = analyse(dec[t["a"] : t["b"]], t["name"], t["bar"], t["bars"])
        quiet = dec[t["a"] - roll - gap + int(0.1 * SR) : t["a"] - roll - int(0.1 * SR)]
        stats["gap"] = float(np.max(np.abs(quiet)))
        rows.append((t, stats))
    print()
    print(f"{'track':9s} {'start':>8s} {'end':>8s} {'len':>6s} {'peak':>6s} {'rms':>6s} {'LUFS':>6s} {'clip':>4s} {'seam':>7s} {'ref':>7s} {'seam2':>7s} {'ref':>7s} {'bars':>5s} {'gap':>7s}  spectrum % (20-120 / -400 / -1.5k / -5k / -20k)")
    for t, st in rows:
        r = regions[t["name"]]
        print(
            f"{t['name']:9s} {r['start']:8.3f} {r['end']:8.3f} {r['end'] - r['start']:6.2f} {st['peak']:6.2f} {st['rms']:6.2f} {st['lufs']:6.2f} {st['clipped']:4d}"
            f" {st['seam']:7.4f} {st['seam_ref']:7.4f} {st['seam2']:7.4f} {st['seam2_ref']:7.4f} {st['bar_spread']:5.1f} {st['gap']:7.5f}  "
            + " / ".join(f"{b:.0f}" for b in st["bands"])
        )
        assert st["clipped"] == 0, f"{t['name']} clips"
        assert abs(st["lufs"] - target) < 2.5, f"{t['name']} is {st['lufs'] - target:+.1f} dB off the target loudness"
        # playback volume evens out whatever difference in loudness is left
        r["volume"] = round(min(0.45, max(0.2, VOLUME * db(target - st["lufs"]))), 3)
        assert st["seam"] <= st["seam_ref"] * 2, f"{t['name']}: the loop point would click"
        assert st["gap"] < 0.01, f"{t['name']}: the gap before it is not silent"

    meta = {
        "file": "music.ogg",
        "length": round(len(out) / SR, 4),
        "loop": True,
        "volume": VOLUME,
        "tracks": regions,
    }
    with open(os.path.join(OUT_DIR, "music.json"), "w") as fh:
        json.dump(meta, fh, indent="\t")
        fh.write("\n")


if __name__ == "__main__":
    main()
