"""Scores and arrangements for the Order Up! place themes (everything except the
default kitchen tune, which lives in music.py).

Each tune is an original composition written out below: a chord chart, a melody
in a tiny text notation and an arrangement function. `music.py` renders them all
and packs them into one sprite file; nothing here writes to disk.

Melody notation, one string per bar: tokens separated by spaces, `E5` is one grid
step of E5, `E5:3` three steps, `.` / `.:2` are rests. Every bar must add up to
the song's steps per bar; every pitch must be in the song's scale (both asserted).
"""

from __future__ import annotations

import re

import numpy as np

from synth import (
    SR, TAU, bandpass, bell, const, convolve, fade, highpass, lowpass, mallet, noise, osc, perc, pluck, reverb_ir,
    sweep, tvec,
)

# ------------------------------------------------------------------ pitch helpers

_SEMIS = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}
QUALITY = {
    "": (0, 4, 7),
    "m": (0, 3, 7),
    "7": (0, 4, 7, 10),
    "m7": (0, 3, 7, 10),
    "maj7": (0, 4, 7, 11),
    "5": (0, 7),
    "aug": (0, 4, 8),
    "m7b5": (0, 3, 6, 10),
}


def pc(name: str) -> int:
    """Pitch class of 'F#', 'Bb', ..."""
    acc = sum(1 if ch == "#" else -1 for ch in name[1:])
    return (_SEMIS[name[0]] + acc) % 12


def midi(name: str) -> int:
    m = re.fullmatch(r"([A-G][#b]*)(-?\d+)", name)
    assert m, f"bad pitch {name}"
    return 12 * (int(m.group(2)) + 1) + _SEMIS[m.group(1)[0]] + sum(1 if ch == "#" else -1 for ch in m.group(1)[1:])


def hz(m: float) -> float:
    return 440.0 * 2 ** ((m - 69) / 12)


def chord_pcs(name: str) -> tuple[int, ...]:
    m = re.fullmatch(r"([A-G][#b]?)(.*)", name)
    assert m and m.group(2) in QUALITY, f"bad chord {name}"
    root = pc(m.group(1))
    return tuple((root + iv) % 12 for iv in QUALITY[m.group(2)])


def voice(name: str, lo: str) -> list[int]:
    """Close voicing: each chord tone at its lowest pitch at or above `lo`."""
    base = midi(lo)
    return sorted(base + (p - base) % 12 for p in chord_pcs(name))


def root(name: str, lo: str = "E2") -> int:
    base = midi(lo)
    return base + (chord_pcs(name)[0] - base) % 12


def parse_bar(text: str) -> tuple[list[tuple[int, int, str]], int]:
    out, step = [], 0
    for tok in text.split():
        p, _, n = tok.partition(":")
        length = int(n or 1)
        if p != ".":
            out.append((step, length, p))
        step += length
    return out, step


# ------------------------------------------------------------------ the song container


class Song:
    def __init__(self, name: str, title: str, bpm: float, bars: int, key: str, scale: str, chords: list, melody: list[str],
                 beats: int = 4, steps: int = 8, swing: float = 0.0, seed: int = 1) -> None:
        self.name, self.title, self.bpm, self.bars, self.key = name, title, bpm, bars, key
        self.beats, self.steps, self.swing = beats, steps, swing
        self.beat = 60.0 / bpm
        self.bar = self.beat * beats
        self.step = self.bar / steps
        self.length = self.bar * bars
        self.scale = {pc(p) for p in scale.split()}
        self.chords = chords
        self.melody = [parse_bar(b)[0] for b in melody]
        self.rng = np.random.default_rng(seed)
        n = int(round((self.length + 3.0) * SR))
        self.dry = np.zeros((n, 2))
        self.send = np.zeros(n)
        self.energy: dict[str, float] = {}
        self._check(melody)

    def _check(self, raw: list[str]) -> None:
        assert len(self.chords) == self.bars, f"{self.name}: {len(self.chords)} chord bars for {self.bars} bars"
        assert len(raw) == self.bars, f"{self.name}: {len(raw)} melody bars for {self.bars} bars"
        strong = hits = 0
        for b, text in enumerate(raw):
            notes, total = parse_bar(text)
            assert total == self.steps, f"{self.name} bar {b + 1}: {total} steps, wanted {self.steps}"
            for step, _, p in notes:
                assert midi(p) % 12 in self.scale, f"{self.name} bar {b + 1}: {p} is outside the scale"
                if step in (0, self.steps // 2):
                    strong += 1
                    hits += midi(p) % 12 in chord_pcs(self.chord(b, step))
        self.chord_tone_share = hits / max(strong, 1)

    def chord(self, bar: int, step: float = 0) -> str:
        c = self.chords[bar % self.bars]
        if isinstance(c, tuple):
            return c[0] if step < self.steps / 2 else c[1]
        return c

    def halves(self, bar: int) -> list[tuple[int, int, str]]:
        """(first step, length in steps, chord) for each chord in the bar."""
        c = self.chords[bar]
        if isinstance(c, tuple):
            h = self.steps // 2
            return [(0, h, c[0]), (h, self.steps - h, c[1])]
        return [(0, self.steps, c)]

    def at(self, bar: int, step: float) -> float:
        t = bar * self.bar + step * self.step
        if int(step) == step and int(step) % 2 == 1:
            t += self.swing * self.step
        return t

    def add(self, x: np.ndarray, at: float, gain: float = 1.0, pan: float = 0.0, send: float = 0.0, group: str = "misc") -> None:
        if at < 0:  # a pickup into bar 1 belongs at the end of the loop
            at += self.length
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

    def put(self, x: np.ndarray, bar: int, step: float, gain: float = 1.0, pan: float = 0.0, send: float = 0.0, group: str = "misc") -> None:
        self.add(x, self.at(bar, step), gain, pan, send, group)

    def finish(self, wet: float = 0.16, room: float = 0.9) -> np.ndarray:
        """Reverb, then fold the tail onto the head so decays ring across the loop point."""
        out = self.dry.copy()
        n = len(out)
        out[:, 0] += convolve(self.send, reverb_ir(room, np.random.default_rng(1)))[:n] * wet
        out[:, 1] += convolve(self.send, reverb_ir(room, np.random.default_rng(2)))[:n] * wet
        length = int(round(self.length * SR))
        tail = out[length:]
        out = out[:length].copy()
        out[: len(tail)] += tail
        return out

    def shares(self) -> str:
        tot = sum(self.energy.values())
        return "  ".join(f"{g} {100 * e / tot:.0f}%" for g, e in sorted(self.energy.items(), key=lambda kv: -kv[1]))


# ------------------------------------------------------------------ instruments

SQUARE = (1, 0, 1 / 3, 0, 1 / 5, 0, 1 / 7, 0, 1 / 9)
SAW = tuple(1 / n for n in range(1, 13))
REED = (1, 0.55, 0.42, 0.2, 0.22, 0.08, 0.1)
BRASS = (1, 0.7, 0.55, 0.4, 0.28, 0.18, 0.1, 0.06)
PURE = (1, 0.12, 0.04)
ORGAN = (1, 0.6, 0.0, 0.35, 0.0, 0.0, 0.0, 0.15)


def _safe(freq: float, harm) -> tuple:
    """Drop partials that would alias."""
    return tuple(a if (i + 1) * freq < SR * 0.45 else 0.0 for i, a in enumerate(harm))


def sustain(freq: float, dur: float, harm=PURE, a: float = 0.02, r: float = 0.06, vib: float = 0.0, vib_hz: float = 5.5,
            lp: float | None = None, f_from: float | None = None, glide: float = 0.05, swell: float = 0.0) -> np.ndarray:
    """Held tone (winds, reeds, synth leads): smooth attack and release, optional vibrato and slide-in."""
    d = dur + r
    t = tvec(d)
    f = const(freq, d)
    if f_from:
        f = f * (f_from / freq) ** np.exp(-t / glide)
    if vib:
        f = f * (1 + vib * np.sin(TAU * vib_hz * t) * np.clip(t / 0.18, 0, 1))
    env = np.sin(np.clip(t / a, 0, 1) * np.pi / 2) ** 2 * np.sin(np.clip((d - t) / r, 0, 1) * np.pi / 2) ** 2
    if swell:
        env = env * (1 - swell + swell * np.clip(t / max(dur, 1e-3), 0, 1))
    x = osc(f, _safe(max(freq, f_from or 0), harm)) * env
    return lowpass(x, lp) * env if lp else x


def struck(freq: float, dur: float, harm=PURE, a: float = 0.002, rate: float = 5.0, lp: float | None = None) -> np.ndarray:
    """Plucked / struck additive tone that dies away."""
    t = tvec(dur)
    x = osc(const(freq, dur), _safe(freq, harm)) * perc(t, a, rate)
    if lp:
        x = lowpass(x, lp)
    return fade(x, 0.001, 0.02)


def bass_note(freq: float, dur: float, rate: float = 3.4, lp: float = 1100) -> np.ndarray:
    d = dur + 0.08
    t = tvec(d)
    f = const(freq, d) * (1 + 0.5 * np.exp(-t * 90))
    x = osc(f, (1, 0.6, 0.32, 0.16, 0.08)) * perc(t, 0.004, rate) * np.clip((d - t) / 0.07, 0, 1)
    return fade(lowpass(x, lp), 0.002, 0.02)


def synth_bass(freq: float, dur: float, lp: float = 700) -> np.ndarray:
    d = dur + 0.04
    t = tvec(d)
    x = osc(const(freq, d), _safe(freq, SAW)) * perc(t, 0.004, 5.0) * np.clip((d - t) / 0.04, 0, 1)
    return fade(lowpass(x, lp), 0.002, 0.01)


def tuba(freq: float, dur: float) -> np.ndarray:
    return sustain(freq, dur, (1, 0.6, 0.42, 0.25, 0.12, 0.06), a=0.03, r=0.07, lp=650)


def epiano(freq: float, dur: float) -> np.ndarray:
    t = tvec(dur)
    index = 1.1 * np.exp(-t * 7) + 0.25
    x = np.sin(TAU * freq * t + index * np.sin(TAU * freq * t)) * perc(t, 0.003, 2.6)
    x += 0.12 * np.sin(TAU * freq * 7 * t) * perc(t, 0.001, 30) if freq * 7 < SR * 0.45 else 0
    return fade(x, 0.001, 0.05)


def vibes(freq: float, dur: float) -> np.ndarray:
    x = mallet(freq, dur, 0.45, 2.6)
    return x * (1 + 0.22 * np.sin(TAU * 5.0 * tvec(dur)[: len(x)]))


def steel(freq: float, dur: float) -> np.ndarray:
    t = tvec(dur)
    x = np.zeros_like(t)
    for ratio, amp, rate in ((1, 1.0, 5.5), (2.0, 0.55, 7.5), (3.01, 0.2, 11), (4.02, 0.1, 15)):
        if freq * ratio < SR * 0.45:
            x += amp * np.sin(TAU * freq * ratio * t) * perc(t, 0.002, rate)
    return fade(x * (1 + 0.1 * np.sin(TAU * 6 * t)), 0.001, 0.03)


def glock(freq: float, dur: float) -> np.ndarray:
    return bell(freq, dur, 4.0, ((1, 1.0), (2.76, 0.3), (5.4, 0.12)))


def harpsichord(freq: float, dur: float) -> np.ndarray:
    harm = tuple((1.0 if n % 2 else 0.7) / n**0.8 for n in range(1, 15))
    x = struck(freq, dur, harm, 0.001, 5.5)
    return fade(lowpass(highpass(x, 180), 5000), 0.0005, 0.03)


def koto(freq: float, dur: float) -> np.ndarray:
    return lowpass(pluck(freq, dur, 0.9965, 0.55, seed=3), 5000)


def banjo(freq: float, dur: float) -> np.ndarray:
    return highpass(pluck(freq, dur, 0.990, 1.0, seed=5), 280)


def nylon(freq: float, dur: float) -> np.ndarray:
    return pluck(freq, dur, 0.9955, 0.4, seed=2)


def pad(song: Song, freqs, dur: float, lp: float = 2400, wobble: float = 0.0) -> np.ndarray:
    d = dur + 0.25
    t = tvec(d)
    x = np.zeros_like(t)
    for fr in freqs:
        for det in (-0.25, 0.25):
            f = const(fr * (1 + det / 100), d)
            if wobble:
                f = f * (1 + wobble * np.sin(TAU * 3.1 * t + det * 8))
            x += osc(f, (1, 0.3, 0.1), phase=song.rng.uniform(0, TAU))
    env = np.sin(np.clip(t / 0.12, 0, 1) * np.pi / 2) ** 2 * np.clip((d - t) / 0.25, 0, 1)
    return lowpass(x, lp) * env / len(freqs)


# --- percussion (each takes the song's rng so a tune renders the same every time)


def kick(rng, punch: float = 1.0) -> np.ndarray:
    d = 0.22
    t = tvec(d)
    x = osc(sweep(150, 58, d, 0.45)) * perc(t, 0.002, 21)
    x += lowpass(noise(d, rng), 2500) * perc(t, 0.0005, 220) * 0.25 * punch
    return fade(x, 0.001, 0.03)


def clap(rng) -> np.ndarray:
    d = 0.16
    x = np.zeros(int(d * SR))
    for at, g in ((0.0, 0.7), (0.011, 0.8), (0.023, 1.0)):
        bd = d - at
        b = bandpass(noise(bd, rng), 900, 3200) * perc(tvec(bd), 0.001, 55 if at < 0.02 else 26)
        i = int(at * SR)
        x[i : i + len(b)] += b[: len(x) - i] * g
    return fade(x, 0.001, 0.03)


def snare(rng, rate: float = 28) -> np.ndarray:
    d = 0.2
    t = tvec(d)
    x = bandpass(noise(d, rng), 1200, 7000) * perc(t, 0.001, rate) + 0.5 * np.sin(TAU * 190 * t) * perc(t, 0.001, 40)
    return fade(x, 0.0005, 0.03)


def brush(rng) -> np.ndarray:
    d = 0.14
    t = tvec(d)
    return fade(bandpass(noise(d, rng), 2500, 8000) * perc(t, 0.012, 30), 0.002, 0.03)


def hat(rng, d: float = 0.05) -> np.ndarray:
    t = tvec(d)
    return fade(highpass(noise(d, rng), 7000) * perc(t, 0.002, 4.5 / d), 0.001, 0.01)


def shaker(rng, accent: bool) -> np.ndarray:
    d = 0.09 if accent else 0.06
    t = tvec(d)
    x = highpass(noise(d, rng), 5500) * perc(t, 0.006 if accent else 0.004, 55 if accent else 85)
    return fade(lowpass(x, 12000), 0.002, 0.02)


def ride(rng) -> np.ndarray:
    d = 0.35
    t = tvec(d)
    x = highpass(noise(d, rng), 6000) * perc(t, 0.001, 14) * 0.6
    for fr in (3100.0, 4470.0, 5830.0):
        x += 0.12 * np.sin(TAU * fr * t) * perc(t, 0.001, 9)
    return fade(x, 0.0005, 0.05)


def rim() -> np.ndarray:
    d = 0.06
    t = tvec(d)
    return fade(np.sin(TAU * 1750 * t) * perc(t, 0.0005, 90) + 0.4 * np.sin(TAU * 820 * t) * perc(t, 0.0005, 70), 0.0005, 0.01)


def woodblock(freq: float) -> np.ndarray:
    d = 0.1
    t = tvec(d)
    x = np.sin(TAU * freq * t) * perc(t, 0.001, 55) + np.sin(TAU * freq * 2.71 * t) * perc(t, 0.001, 90) * 0.3
    return fade(x, 0.0005, 0.02)


def tom(freq: float, d: float = 0.3) -> np.ndarray:
    t = tvec(d)
    return fade(osc(sweep(freq * 1.5, freq, d, 0.3), (1, 0.25)) * perc(t, 0.002, 12), 0.001, 0.04)


def conga(rng, freq: float, slap: bool = False) -> np.ndarray:
    d = 0.18
    t = tvec(d)
    x = osc(sweep(freq * 1.25, freq, d, 0.2), (1, 0.3)) * perc(t, 0.001, 30 if slap else 18)
    if slap:
        x += bandpass(noise(d, rng), 1500, 5000) * perc(t, 0.0005, 80) * 0.5
    return fade(x, 0.0005, 0.03)


def cowbell() -> np.ndarray:
    d = 0.16
    t = tvec(d)
    x = np.sign(np.sin(TAU * 545 * t)) + np.sign(np.sin(TAU * 815 * t))
    return fade(bandpass(x, 500, 3500) * perc(t, 0.001, 28), 0.0005, 0.03)


def sleigh(rng) -> np.ndarray:
    d = 0.16
    t = tvec(d)
    x = highpass(noise(d, rng), 5000) * (0.6 + 0.4 * np.sin(TAU * 38 * t)) * perc(t, 0.004, 24)
    for fr in (6200.0, 7900.0):
        x += 0.2 * np.sin(TAU * fr * t) * perc(t, 0.002, 30)
    return fade(x, 0.001, 0.03)


def triangle() -> np.ndarray:
    d = 0.5
    t = tvec(d)
    x = sum(a * np.sin(TAU * fr * t) for fr, a in ((4200.0, 1.0), (5650.0, 0.5), (8300.0, 0.3)))
    return fade(x * perc(t, 0.001, 9), 0.0005, 0.05)


def crash(rng) -> np.ndarray:
    d = 1.2
    t = tvec(d)
    return fade(highpass(noise(d, rng), 3500) * perc(t, 0.002, 4.5), 0.001, 0.2)


def zap(f0: float = 2400, f1: float = 300, d: float = 0.09) -> np.ndarray:
    t = tvec(d)
    return fade(osc(sweep(f0, f1, d, 0.6), (1, 0.3)) * perc(t, 0.002, 30), 0.0005, 0.02)


def bubble(freq: float) -> np.ndarray:
    d = 0.09
    t = tvec(d)
    return fade(osc(sweep(freq, freq * 1.9, d, 1.6)) * perc(t, 0.004, 32), 0.001, 0.02)


def gong(freq: float) -> np.ndarray:
    return bell(freq, 2.2, 1.6, ((1, 1.0), (1.48, 0.6), (2.03, 0.45), (2.9, 0.25), (4.1, 0.12)))


# ------------------------------------------------------------------ shared arranging moves


def play_melody(song: Song, voice_fn, gain: float, pan: float = 0.1, send: float = 0.6, bars=None, octave: int = 0,
                hold: float = 0.25, max_len: float = 1.2, legato: bool = False, group: str = "melody") -> None:
    prev = None
    for bar in bars if bars is not None else range(song.bars):
        for step, length, p in song.melody[bar]:
            f = hz(midi(p) + 12 * octave)
            dur = length * song.step
            vel = (1.0 if step in (0, song.steps // 2) else 0.86) * song.rng.uniform(0.94, 1.04)
            x = voice_fn(f, dur * 0.95, prev) if legato else voice_fn(f, min(dur + hold, max_len))
            song.put(x, bar, step, gain * vel, pan, send, group)
            prev = f


def shift_in_scale(song: Song, m: int, degrees: int) -> int:
    """Move a scale note by a number of scale degrees (for parallel thirds)."""
    step = 1 if degrees > 0 else -1
    for _ in range(abs(degrees)):
        m += step
        while m % 12 not in song.scale:
            m += step
    return m


# ------------------------------------------------------------------ plaza

PLAZA = dict(
    name="plaza",
    title="Food Court Stroll",
    bpm=96,
    bars=12,
    key="F major",
    scale="F G A Bb C D E",
    chords=["Fmaj7", "Dm7", "Gm7", "C7", "Fmaj7", "Dm7", "Gm7", "C7", "Bbmaj7", "Am7", "Gm7", "C7"],
    melody=[
        "A4:3 C5 F5:2 E5:2",
        "D5:3 C5 A4:4",
        "Bb4:3 D5 G5:2 F5:2",
        "E5:3 D5 C5:2 .:2",
        "A4 C5 F5:2 A5:2 G5 F5",
        "F5:3 E5 D5:2 A4:2",
        "Bb4 D5 G5:2 Bb5:2 A5 G5",
        "G5:3 E5 C5:4",
        "D5:2 F5 A5:3 F5:2",
        "C5:2 E5 G5:3 E5:2",
        "Bb4:2 D5 F5:3 D5 Bb4",
        "C5:2 E5 G5:2 E5 D5 C5",
    ],
)


def plaza() -> Song:
    """Relaxed bossa: nylon guitar tune over electric piano, soft bass, rim clicks and a shaker."""
    s = Song(**PLAZA, seed=96)
    rng = s.rng
    k, r = kick(rng, 0.5), rim()
    for bar in range(s.bars):
        ch = s.chord(bar)
        low = hz(root(ch, "E2"))
        fifth = low * (1.5 if low < 110 else 0.75)
        for step, length, f in ((0, 2.6, low), (3, 0.9, fifth), (4, 2.6, low), (7, 0.9, fifth)):
            s.put(bass_note(f, length * s.step, 3.0, 800), bar, step, 0.12, group="bass")
        for step in (0, 3, 6) if bar % 2 == 0 else (2, 5):
            for i, m in enumerate(voice(ch, "A3")):
                s.put(epiano(hz(m), 0.9), bar, step, 0.085 * rng.uniform(0.9, 1.05), -0.3 + 0.12 * i, 0.6, "keys")
            s.put(r, bar, step, 0.13, 0.3, 0.5, "perc")
        for step in (0, 4):
            s.put(k, bar, step, 0.26, group="kick")
        s.put(k, bar, 3, 0.14, group="kick")
        for step in range(8):
            s.put(shaker(rng, step % 2 == 1), bar, step, 0.1 if step % 2 else 0.06, 0.4, group="shaker")
    play_melody(s, nylon, 0.8, 0.12, 0.6, max_len=1.1)
    play_melody(s, vibes, 0.1, -0.15, 0.8, bars=range(8, 12), octave=1)
    return s


# ------------------------------------------------------------------ night (bistro, drive-in)

NIGHT = dict(
    name="night",
    title="After Hours Special",
    bpm=112,
    bars=12,
    key="G minor blues",
    scale="G A Bb C Db D Eb E F F#",
    swing=0.3,
    chords=["Gm7", "Cm7", "Gm7", "Gm7", "Cm7", "Cm7", "Gm7", "Gm7", "Eb7", "D7", "Gm7", ("Am7b5", "D7")],
    melody=[
        "D5:2 Bb4 G4 . Bb4 D5:2",
        "Eb5:2 C5 G4 . C5 Eb5:2",
        "D5 F5 G5:2 F5 D5 Bb4:2",
        "G4:3 .:3 D5 Db5",
        "C5:2 Eb5 G5 . Eb5 C5:2",
        "Bb4 C5 Eb5:2 F5 Eb5 C5:2",
        "D5 F5 G5:2 Bb5:2 G5 F5",
        "D5:3 .:3 G5 A5",
        "Bb5:2 G5 Eb5 . G5 Bb5:2",
        "A5:2 F#5 D5 . F#5 A5:2",
        "G5 F5 D5:2 Bb4 D5 G4:2",
        "A4:2 C5 Eb5 D5:2 F#5 A5",
    ],
)


def night() -> Song:
    """Swung twelve-bar minor blues: vibraphone tune, walking bass, ride cymbal and brushes."""
    s = Song(**NIGHT, seed=112)
    rng = s.rng
    for bar in range(s.bars):
        halves = s.halves(bar)
        nxt = root(s.chord((bar + 1) % s.bars), "E2")
        # walking bass: root, third, fifth, then a semitone approach to the next root
        if len(halves) == 1:
            pcs = chord_pcs(halves[0][2])
            base = root(halves[0][2], "E2")
            walk = [base, base + (pcs[1] - pcs[0]) % 12, base + (pcs[2] - pcs[0]) % 12]
        else:
            a, b = root(halves[0][2], "E2"), root(halves[1][2], "E2")
            walk = [a, a + (chord_pcs(halves[0][2])[1] - a) % 12, b]
        walk.append(nxt + (1 if walk[-1] > nxt else -1))
        for i, m in enumerate(walk):
            s.put(bass_note(hz(m), 1.7 * s.step, 4.2, 900), bar, i * 2, 0.23 * rng.uniform(0.92, 1.05), group="bass")
        # comping: the "and of two", plus a push into the next bar on even bars
        for step in (3, 7) if bar % 2 else (3,):
            ch = s.chord(bar, step)
            for i, m in enumerate(voice(ch, "G3")):
                s.put(epiano(hz(m), 0.5), bar, step, 0.14, -0.35 + 0.1 * i, 0.6, "keys")
        for step in (0, 2, 3, 4, 6, 7):
            s.put(ride(rng), bar, step, 0.17 if step % 2 == 0 else 0.11, 0.35, 0.3, "ride")
        for step in (2, 6):
            s.put(brush(rng), bar, step, 0.34, -0.2, 0.4, "brush")
            s.put(hat(rng, 0.04), bar, step, 0.1, 0.25, group="ride")
        s.put(kick(rng, 0.3), bar, 0, 0.16, group="kick")
    play_melody(s, vibes, 0.24, 0.1, 0.7, max_len=1.4, hold=0.4)
    return s


# ------------------------------------------------------------------ east (bamboo, market)

EAST = dict(
    name="east",
    title="Paper Lantern Hop",
    bpm=108,
    bars=12,
    key="D major pentatonic",
    scale="D E F# A B",
    chords=["D5", "D5", "B5", "B5", "G5", "A5", "D5", "D5", "G5", "A5", "B5", "A5"],
    melody=[
        "F#5 A5 B5:2 A5 F#5 E5:2",
        "D5 E5 F#5:2 A5:4",
        "B5 A5 F#5:2 E5 F#5 B4:2",
        "D5 E5 F#5:2 B5:4",
        "D6 B5 A5:2 B5 A5 F#5:2",
        "E5 F#5 A5:2 B5:2 A5:2",
        "F#5 A5 D6:2 B5 A5 F#5:2",
        "E5 F#5 D5:2 .:4",
        "B5:2 D6 B5 A5:2 B5:2",
        "A5:2 B5 A5 E5:2 F#5:2",
        "D6 B5 A5 F#5 B5:2 F#5:2",
        "E5 A5 E5 F#5 A5:2 B5:2",
    ],
)


def east() -> Song:
    """Pentatonic hop: plucked zither tune with grace notes, a breathy flute, drum and woodblock."""
    s = Song(**EAST, seed=108)
    rng = s.rng
    flute_line = ["A4", "A4", "F#4", "B4", "B4", "A4", "A4", None, "D5", "E5", "F#5", "E5"]
    for bar in range(s.bars):
        ch = s.chord(bar)
        low = root(ch, "G2")
        for step, m, g in ((0, low, 0.2), (3, low + 7, 0.12), (4, low, 0.17), (6, low + 7, 0.12)):
            s.put(pluck(hz(m), 0.6, 0.997, 0.35, seed=7), bar, step, g * 1.6, -0.1, 0.4, "bass")
        # open-fifth strum on the half bar
        for i, m in enumerate(voice(ch, "D4") + [voice(ch, "D4")[0] + 12]):
            s.put(koto(hz(m), 0.7), bar, 4 + i * 0.06, 0.22, -0.4, 0.6, "strum")
        if flute_line[bar]:
            s.put(sustain(hz(midi(flute_line[bar])), s.bar * 0.9, (1, 0.25, 0.08), a=0.09, r=0.2, vib=0.004, swell=0.3), bar, 0, 0.04, 0.35, 0.8, "flute")
        for step in (0, 3, 4):
            s.put(tom(92.0 if step != 3 else 120.0, 0.28), bar, step, 0.2 if step == 0 else 0.13, 0.0, 0.4, "drum")
        for step in (2, 6):
            s.put(woodblock(1100.0), bar, step, 0.15, 0.3, 0.5, "perc")
        s.put(woodblock(1480.0), bar, 7, 0.09, 0.4, 0.5, "perc")
        if bar % 4 == 0:
            s.put(gong(hz(midi("D4"))), bar, 0, 0.07, -0.2, 0.9, "perc")
    # bar 8 answers the tune on the flute
    for step, length, p in parse_bar(".:4 A5 B5 D6:2")[0]:
        s.put(sustain(hz(midi(p)), length * s.step * 0.9, (1, 0.25, 0.08), a=0.04, r=0.08, vib=0.004), 7, step, 0.1, 0.35, 0.8, "flute")
    for bar in range(s.bars):
        for step, length, p in s.melody[bar]:
            m = midi(p)
            vel = (1.0 if step in (0, 4) else 0.86) * rng.uniform(0.94, 1.04)
            if step == 0:  # grace note from the scale step below
                s.add(koto(hz(shift_in_scale(s, m, -1)), 0.08), s.at(bar, 0) - 0.045, 0.3, 0.1, 0.6, "melody")
            s.put(koto(hz(m), min(length * s.step + 0.5, 1.4)), bar, step, 0.75 * vel, 0.1, 0.7, "melody")
    return s


# ------------------------------------------------------------------ western (saloon, canyon, camp, taqueria)

_W1 = "D5:2 G5:2 B5:3 A5"
_W2 = "G5:2 D5:2 B4:4"
_W3 = "E5:2 G5:2 C6:3 B5"
WESTERN = dict(
    name="western",
    title="Tumbleweed Trot",
    bpm=132,
    bars=16,
    key="G major",
    scale="G A B C D E F#",
    chords=["G", "G", "C", "G", "G", "Em", "D", "D7", "G", "G", "C", "G", "C", "G", "D7", "G"],
    melody=[
        _W1,
        _W2,
        _W3,
        "B5 G5 D5:2 G5:4",
        "D5:2 G5:2 B5:3 D6",
        "E6:2 B5:2 G5:4",
        "F#5:2 A5:2 D6:2 C6 B5",
        "A5:6 .:2",
        _W1,
        _W2,
        _W3,
        "B5 G5 D5:2 G5:2 A5 B5",
        "C6:2 G5:2 E5:2 G5:2",
        "B5:2 G5:2 D5:2 G5:2",
        "A5 B5 C6 A5 F#5:2 D5:2",
        "G5:5 .:3",
    ],
)


def western() -> Song:
    """Trail tune: whistled melody over a boom-chick guitar, banjo roll and clip-clop blocks."""
    s = Song(**WESTERN, seed=132)
    rng = s.rng

    def whistle(f: float, dur: float, prev: float | None) -> np.ndarray:
        x = sustain(f, dur, (1, 0.05), a=0.035, r=0.07, vib=0.006, vib_hz=5.8, f_from=f * 0.96, glide=0.03)
        breath = bandpass(noise(len(x) / SR, rng), f * 0.8, f * 1.6)[: len(x)]
        return x + 0.05 * breath * np.abs(x)

    def horn(f: float, dur: float, prev: float | None) -> np.ndarray:
        return sustain(f, dur, BRASS, a=0.03, r=0.06, vib=0.004, lp=2600)

    for bar in range(s.bars):
        ch = s.chord(bar)
        low = hz(root(ch, "E2"))
        fifth = low * (1.5 if low < 110 else 0.75)
        s.put(bass_note(low, 2.4 * s.step), bar, 0, 0.23, group="bass")
        s.put(bass_note(fifth, 2.4 * s.step), bar, 4, 0.2, group="bass")
        if bar % 4 == 3:
            s.put(bass_note(low, 0.9 * s.step), bar, 7, 0.16, group="bass")
        chord = voice(ch, "G3")
        for step in (2, 6):  # the "chick"
            for i, m in enumerate(chord[::-1]):
                s.put(nylon(hz(m), 0.3), bar, step + i * 0.04, 0.42, -0.35, 0.5, "guitar")
        roll = [chord[0], chord[2], chord[1] + 12, chord[2], chord[0] + 12, chord[2], chord[1] + 12, chord[2]]
        for step, m in enumerate(roll):
            s.put(banjo(hz(m), 0.3), bar, step, 0.2 * (1.15 if step % 2 == 0 else 0.9), 0.4, 0.4, "banjo")
        for step, fr in ((0, 1250.0), (1, 880.0), (4, 1250.0), (5, 880.0)):  # clip-clop
            s.put(woodblock(fr), bar, step, 0.24 if fr > 1000 else 0.19, -0.15, 0.5, "clop")
        for step in range(8):
            s.put(brush(rng), bar, step, 0.2 if step % 2 == 0 else 0.11, 0.2, 0.3, "brush")
    play_melody(s, whistle, 0.15, 0.1, 0.7, legato=True)
    # second time round a soft horn harmonises a third below
    for bar in range(8, 16):
        for step, length, p in s.melody[bar]:
            m = shift_in_scale(s, midi(p), -2)
            s.put(horn(hz(m), length * s.step * 0.85, None), bar, step, 0.04, -0.2, 0.7, "horn")
    return s


# ------------------------------------------------------------------ spooky (manor, castle)

_S = ["A4 . C5 . E5 .", "A5:2 G#5 A5 E5:2", "D5 . F5 . A5 .", "C6:2 B5 C6 A5:2"]
SPOOKY = dict(
    name="spooky",
    title="Tiptoe Manor",
    bpm=144,
    bars=24,
    beats=3,
    steps=6,
    key="A minor (harmonic)",
    scale="A B C D E F G G#",
    chords=["Am", "Am", "Dm", "Am", "E7", "E7", "Am", "Am"]
    + ["Am", "Am", "Dm", "Am", "F", "E7", "Am", "Am"]
    + ["F", "F", "C", "C", "Dm", "Dm", "E7", "E7"],
    melody=_S
    + ["E5 . G#5 . B5 .", "D6:2 C6 B5 G#5:2", "A5 C6 E6:2 C6:2", "A5:4 .:2"]
    + _S
    + ["F5 . A5 . C6 .", "B5:2 G#5 B5 E5:2", "A5 E5 C5:2 E5:2", "A4:4 .:2"]
    + ["C6:3 A5 F5:2", "A5:3 F5 C5:2", "E6:3 C6 G5:2", "G5:3 E5 C5:2", "F5 A5 D6:2 F6:2", "E6 D6 A5:2 F5:2", "E5 G#5 B5 D6 B5 G#5", "E6:3 . E5 G#5"],
)


def spooky() -> Song:
    """Tiptoeing minor waltz: harpsichord and celesta, pizzicato oom-pah-pah, a wobbly theremin."""
    s = Song(**SPOOKY, seed=144)
    rng = s.rng
    ghost = ["A5", "C6", "G5", "E5", "F5", "A5", "G#5", "B5"]
    prev = None
    for bar in range(s.bars):
        ch = s.chord(bar)
        low = root(ch, "E2")
        s.put(pluck(hz(low), 0.5, 0.994, 0.3, seed=9), bar, 0, 0.5, 0.0, 0.4, "bass")
        s.put(bass_note(hz(low), 1.6 * s.step, 5.0, 700), bar, 0, 0.14, group="bass")
        for step in (2, 4):  # pah-pah
            for i, m in enumerate(voice(ch, "A3")[:3]):
                s.put(pluck(hz(m), 0.22, 0.990, 0.5, seed=11), bar, step, 0.3, -0.3 + 0.1 * i, 0.6, "pizz")
            s.put(woodblock(1650.0), bar, step, 0.05, 0.45, 0.5, "perc")
        if bar % 4 == 0:
            s.put(tom(73.0, 0.5), bar, 0, 0.2, 0.0, 0.6, "perc")
        if bar % 8 == 7:
            s.put(triangle(), bar, 4, 0.05, 0.4, 0.8, "perc")
        if bar >= 16:  # the ghost joins for the last eight bars
            f = hz(midi(ghost[bar - 16]))
            s.put(sustain(f, s.bar * 0.97, (1, 0.2, 0.05), a=0.08, r=0.12, vib=0.012, vib_hz=5.2, f_from=prev, glide=0.09), bar, 0, 0.075, -0.35, 0.9, "theremin")
            prev = f
    play_melody(s, harpsichord, 0.2, 0.1, 0.6, hold=0.12, max_len=0.8)
    play_melody(s, lambda f, d: mallet(f, d, 1.1, 5.0), 0.085, 0.3, 0.8, bars=range(8, 24), octave=1, max_len=0.9)
    return s


# ------------------------------------------------------------------ space

SPACE = dict(
    name="space",
    title="Zero-G Kitchen",
    bpm=126,
    bars=16,
    key="A lydian",
    scale="A B C# D# E F# G#",
    chords=["A", "A", "B", "B", "F#m", "F#m", "E", "E", "A", "A", "B", "B", "C#m", "C#m", "B", "E"],
    melody=[
        "E5:3 C#5 A4:2 C#5:2",
        "E5:2 G#5:2 D#5:4",
        "F#5:3 D#5 B4:2 D#5:2",
        "F#5:2 A5:2 G#5:4",
        "A5:3 F#5 C#5:2 F#5:2",
        "A5:2 C#6:2 B5:4",
        "G#5:3 E5 B4:2 E5:2",
        "G#5:2 B5:2 E5:4",
        "E5 A5 C#6:2 E6:2 C#6:2",
        "D#6:2 C#6 A5 G#5:4",
        "F#5 B5 D#6:2 F#6:2 D#6:2",
        "E6:2 D#6 B5 A5:4",
        "G#5:2 C#6:2 E6:3 D#6",
        "C#6:2 G#5:2 E5:4",
        "D#5 F#5 B5:2 D#6:2 B5:2",
        "G#5:2 E5:2 B4:2 D#5:2",
    ],
)


def space() -> Song:
    """Floaty synth pop: gliding sine lead, square-wave arpeggios with an echo, warm pad, soft four-on-the-floor."""
    s = Song(**SPACE, seed=126)
    rng = s.rng

    def lead(f: float, dur: float, prev: float | None) -> np.ndarray:
        return sustain(f, dur, (1, 0.25, 0.0, 0.06), a=0.02, r=0.09, vib=0.005, f_from=prev, glide=0.035)

    six = s.step / 2
    for bar in range(s.bars):
        ch = s.chord(bar)
        tones = voice(ch, "A3")
        up = tones + [tones[0] + 12, tones[1] + 12, tones[2] + 12]
        order = [0, 2, 4, 3, 1, 3, 5, 4, 0, 2, 4, 5, 3, 4, 2, 1] if bar % 2 == 0 else [5, 4, 2, 3, 1, 2, 4, 3, 0, 1, 3, 2, 4, 5, 3, 2]
        for i, idx in enumerate(order):
            x = struck(hz(up[idx] + 12), 0.16, SQUARE, 0.002, 16, lp=3200)
            at = bar * s.bar + i * six
            s.add(x, at, 0.13, -0.45, 0.5, "arp")
            s.add(x, at + 3 * six, 0.05, 0.5, 0.6, "arp")  # dotted-eighth echo
        s.put(pad(s, [hz(m) for m in tones], s.bar), bar, 0, 0.1, 0.0, 0.7, "pad")
        low = hz(root(ch, "E2"))
        for step in range(8):
            s.put(synth_bass(low * (2 if step % 2 else 1), 0.8 * s.step), bar, step, 0.24 if step % 2 == 0 else 0.16, group="bass")
        for step in (0, 2, 4, 6):
            s.put(kick(rng, 0.6), bar, step, 0.34, group="kick")
        for step in (1, 3, 5, 7):
            s.put(hat(rng), bar, step, 0.17, 0.3, group="hat")
        for step in (2, 6):
            s.put(clap(rng), bar, step, 0.22, 0.15, 0.5, "clap")
        if bar % 2 == 1:  # a radar ping somewhere in the scale
            m = midi("A6") + int(rng.choice([0, 2, 4, 7, 9, 11]))
            s.put(struck(hz(m), 0.5, PURE, 0.002, 9), bar, int(rng.choice([3, 5, 7])), 0.07, float(rng.uniform(-0.7, 0.7)), 1.0, "ping")
    play_melody(s, lead, 0.13, 0.05, 0.8, legato=True)
    return s


# ------------------------------------------------------------------ sea (beach, harbor)

_C = ["D5 F5 . Bb5:2 F5 D5 F5", "D5:2 F5 D5:2 Bb4 .:2", "Eb5 G5 . Bb5:2 G5 Eb5 G5", "A5:2 C6 A5:2 F5 .:2"]
SEA = dict(
    name="sea",
    title="Flip-Flop Calypso",
    bpm=120,
    bars=16,
    key="Bb major",
    scale="Bb C D Eb F G A",
    chords=["Bb", "Bb", "Eb", "F", "Bb", "Gm", "Eb", "F", "Bb", "Bb", "Eb", "F", "Eb", "F", "Bb", ("Bb", "F7")],
    melody=_C
    + ["D5 F5 . Bb5:2 D6 Bb5 F5", "G5:2 Bb5 D6:2 Bb5 G5:2", "G5 Bb5 . Eb6:2 Bb5 G5 Eb5", "F5:2 A5 C6:3 .:2"]
    + _C
    + ["Bb5:2 G5 Eb5:2 G5 Bb5:2", "C6:2 A5 F5:2 A5 C6:2", "D6 Bb5 . F5:2 D5 F5 Bb5", "Bb5:3 . A5 G5 F5 Eb5"],
)


def sea() -> Song:
    """Calypso: steel-pan tune, marimba off-beats, bouncing bass, congas and a shaker."""
    s = Song(**SEA, seed=120)
    rng = s.rng
    for bar in range(s.bars):
        for start, length, ch in s.halves(bar):
            low = root(ch, "F2")
            pcs = chord_pcs(ch)
            third, fifth = low + (pcs[1] - pcs[0]) % 12, low + (pcs[2] - pcs[0]) % 12
            line = [(0, 2.4, low, 0.23), (3, 0.9, fifth, 0.17), (4, 1.6, low + 12, 0.17), (6, 1.6, third, 0.19)] if length == 8 else [(start, 2.4, low, 0.23), (start + 3, 0.9, fifth, 0.17)]
            for step, ln, m, g in line:
                s.put(bass_note(hz(m), ln * s.step, 4.0), bar, step, g, group="bass")
        for step in (1, 3, 5, 7):
            ch = s.chord(bar, step)
            for i, m in enumerate(voice(ch, "F4")[:3]):
                s.put(mallet(hz(m), 0.3, 0.6, 9), bar, step, 0.15 * (1.1 if step in (3, 7) else 0.9), -0.4 + 0.1 * i, 0.6, "marimba")
        for step, fr, slap in ((0, 150.0, False), (2, 235.0, True), (3, 235.0, False), (4, 150.0, False), (6, 235.0, True), (7, 200.0, False)):
            s.put(conga(rng, fr, slap), bar, step, 0.2 if slap else 0.24, 0.3 if fr > 200 else 0.15, 0.4, "conga")
        for step in (0, 4):
            s.put(kick(rng, 0.5), bar, step, 0.26, group="kick")
        for step in range(8):
            s.put(shaker(rng, step % 2 == 1), bar, step, 0.2 if step % 2 else 0.11, 0.45, group="shaker")
        if bar % 2 == 1:
            s.put(cowbell(), bar, 6, 0.05, -0.3, 0.5, "perc")
    play_melody(s, steel, 0.3, 0.05, 0.7, max_len=1.0, hold=0.3)
    play_melody(s, steel, 0.1, 0.25, 0.8, bars=range(8, 16), octave=1, max_len=0.6)
    return s


# ------------------------------------------------------------------ frost (glacier)

FROST = dict(
    name="frost",
    title="Snowglobe Slide",
    bpm=120,
    bars=12,
    key="E major",
    scale="E F# G# A B C# D#",
    chords=["E", "C#m", "A", "B", "E", "C#m", "A", "B", "A", "G#m", "F#m", "B"],
    melody=[
        "G#5 B5 E6:2 B5 G#5 B5:2",
        "G#5 C#6 E6:2 C#6:4",
        "A5 C#6 E6:2 C#6 A5 C#6:2",
        "B5 D#6 F#6:2 D#6:4",
        "E6:2 B5 G#5 B5:2 E5:2",
        "E6:2 C#6 G#5 C#6:2 E5:2",
        "C#6:2 A5 E5 A5:2 C#6:2",
        "B5 C#6 D#6 F#6 B5:4",
        "C#6:3 B5 A5:2 E5:2",
        "B5:3 A5 G#5:2 D#5:2",
        "A5:3 G#5 F#5:2 C#5:2",
        "D#5 F#5 B5:2 D#6:2 F#6:2",
    ],
)


def frost() -> Song:
    """Music-box sparkle: glockenspiel tune, celesta arpeggios, sleigh bells and a soft pad."""
    s = Song(**FROST, seed=121)
    rng = s.rng
    for bar in range(s.bars):
        ch = s.chord(bar)
        tones = voice(ch, "B3")
        arp = [tones[0], tones[1], tones[2], tones[0] + 12, tones[2], tones[1] + 12, tones[2], tones[1]]
        for step, m in enumerate(arp):
            s.put(mallet(hz(m), 0.5, 0.9, 7), bar, step, 0.13 * (1.1 if step % 2 == 0 else 0.85), -0.4, 0.7, "celesta")
        s.put(pad(s, [hz(m) for m in tones], s.bar, 2000), bar, 0, 0.07, 0.0, 0.8, "pad")
        low = hz(root(ch, "E2"))
        s.put(bass_note(low, 2.6 * s.step, 3.2, 900), bar, 0, 0.22, group="bass")
        s.put(bass_note(low * (1.5 if low < 110 else 0.75), 2.2 * s.step, 3.2, 900), bar, 4, 0.17, group="bass")
        for step in (0, 2, 4, 6):
            s.put(sleigh(rng), bar, step, 0.13 if step in (0, 4) else 0.09, 0.4, 0.4, "sleigh")
        s.put(kick(rng, 0.3), bar, 0, 0.22, group="kick")
        s.put(rim(), bar, 4, 0.1, -0.2, 0.6, "perc")
        if bar % 2 == 1:
            s.put(triangle(), bar, 6, 0.035, 0.5, 0.9, "perc")
    play_melody(s, glock, 0.22, 0.1, 0.9, max_len=1.3, hold=0.5)
    return s


# ------------------------------------------------------------------ lava (volcano)

LAVA = dict(
    name="lava",
    title="Mount Sizzle Stomp",
    bpm=140,
    bars=16,
    key="D minor",
    scale="D E F G A Bb C C#",
    chords=["Dm", "Dm", "Bb", "A", "Dm", "Dm", "Bb", "A", "F", "C", "Dm", "A", "F", "C", ("Bb", "A"), "Dm"],
    melody=[
        "D5:2 F5 A5:2 F5 D5:2",
        "A5:2 G5 F5:2 E5 D5:2",
        "D5:2 F5 Bb5:2 F5 D5:2",
        "C#5:2 E5 A5:2 G5 E5:2",
        "D5 F5 A5:2 D6:2 A5:2",
        "F6:2 E6 D6:2 A5 F5:2",
        "Bb5 D6 F6:2 D6:2 Bb5:2",
        "A5:2 C#6:2 E6:4",
        "A5:3 C6 F6:2 C6:2",
        "G5:3 C6 E6:2 C6:2",
        "F5:3 A5 D6:2 A5:2",
        "E5 A5 C#6:2 E6:2 C#6:2",
        "F6:2 C6 A5:2 C6 F5:2",
        "E6:2 C6 G5:2 C6 E5:2",
        "D6:2 Bb5:2 C#6:2 A5:2",
        "D6:3 . A5 F5 E5 C#5",
    ],
)


def lava() -> Song:
    """Stomping minor romp: xylophone tune, low brass stabs, driving bass, toms and a backbeat."""
    s = Song(**LAVA, seed=140)
    rng = s.rng
    for bar in range(s.bars):
        for start, length, ch in s.halves(bar):
            low = hz(root(ch, "E2"))
            for step in range(start, start + length):
                up = step % 4 == 3
                s.put(synth_bass(low * (2 if up else 1), 0.75 * s.step, 800), bar, step, 0.15 if step % 2 == 0 else 0.11, group="bass")
            stabs = (0, 3) if length == 8 else (start,)
            for step in stabs:
                for i, m in enumerate(voice(ch, "D3")):
                    s.put(sustain(hz(m), 0.16, BRASS, a=0.012, r=0.05, lp=1900), bar, step, 0.075, -0.3 + 0.15 * i, 0.5, "brass")
        for step in (0, 4):
            s.put(kick(rng), bar, step, 0.38, group="kick")
        s.put(kick(rng), bar, 3, 0.22, group="kick")
        for step in (2, 6):
            s.put(snare(rng), bar, step, 0.3, 0.1, 0.4, "snare")
        for step in range(8):
            s.put(hat(rng, 0.04), bar, step, 0.14 if step % 2 == 0 else 0.08, 0.35, group="hat")
        if bar % 4 == 3:  # tom run into the next phrase
            for i, fr in enumerate((165.0, 140.0, 110.0, 92.0)):
                s.add(tom(fr, 0.22), bar * s.bar + (6 + i * 0.5) * s.step, 0.22, -0.4 + 0.25 * i, 0.4, "tom")
        elif bar % 2 == 1:
            s.put(tom(98.0), bar, 7, 0.2, -0.3, 0.4, "tom")
        if bar % 8 == 0:
            s.put(crash(rng), bar, 0, 0.07, 0.3, 0.5, "crash")
    play_melody(s, lambda f, d: mallet(f, d, 1.25, 11), 0.36, 0.08, 0.6, max_len=0.5, hold=0.15)
    play_melody(s, lambda f, d: sustain(f, d, REED, a=0.02, r=0.05, lp=2400), 0.05, -0.2, 0.6, bars=range(8, 16), octave=-1, hold=0.0, max_len=2.0)
    return s


# ------------------------------------------------------------------ alien (themes starting "alien")

ALIEN = dict(
    name="alien",
    title="Take Me to Your Larder",
    bpm=110,
    bars=12,
    key="C whole-tone",
    scale="C D E F# G# A#",
    chords=["Caug", "Caug", "Daug", "Daug", "Caug", "Eaug", "Daug", "F#aug", "G#aug", "F#aug", "Daug", "Daug"],
    melody=[
        "E5:3 G#5 C6:4",
        "A#5:2 G#5 E5 D5:4",
        "F#5:3 A#5 D6:4",
        "C6:2 A#5 F#5 E5:4",
        "C5 E5 G#5 C6 E6:4",
        "D6:2 C6:2 G#5:4",
        "D5 F#5 A#5 D6 F#6:4",
        "E6:2 D6:2 A#5:4",
        "C6 . C6 . G#5 E5 C5:2",
        "A#5 . A#5 . F#5 D5 A#4:2",
        "D5 E5 F#5 G#5 A#5 C6 D6 E6",
        "F#6:2 .:2 D5:2 .:2",
    ],
)


def alien() -> Song:
    """Wobbly whole-tone oddity: sliding theremin, bubbling blips, a rubbery bass and ray-gun percussion."""
    s = Song(**ALIEN, seed=110)
    rng = s.rng
    steps_wt = [0, 2, 4, 6, 8, 10]

    def theremin(f: float, dur: float, prev: float | None) -> np.ndarray:
        return sustain(f, dur, (1, 0.3, 0.08), a=0.04, r=0.1, vib=0.014, vib_hz=6.0, f_from=prev or f * 0.9, glide=0.06)

    def rubber(f: float, dur: float) -> np.ndarray:
        d = dur + 0.05
        t = tvec(d)
        fr = const(f, d) * (1 + 0.25 * np.exp(-t * 18))  # boing: pitch drops into the note
        x = osc(fr, (1, 0.5, 0.3, 0.2, 0.1)) * perc(t, 0.005, 4.0) * np.clip((d - t) / 0.05, 0, 1)
        return lowpass(x * (0.75 + 0.25 * np.sin(TAU * 7 * t)), 900)

    for bar in range(s.bars):
        ch = s.chord(bar)
        low = hz(root(ch, "E2"))
        for step, mult, g in ((0, 1, 0.25), (3, 1, 0.18), (4, 2 ** (4 / 12), 0.2), (6, 2 ** (8 / 12), 0.2)):
            s.put(rubber(low * mult, 1.5 * s.step), bar, step, g, group="bass")
        s.put(pad(s, [hz(m) for m in voice(ch, "C4")], s.bar, 2200, wobble=0.004), bar, 0, 0.1, 0.0, 0.8, "pad")
        for step in (1, 3, 5, 6, 7):  # bubbles, anywhere in the whole-tone scale
            if rng.random() < 0.7:
                m = midi("C6") + int(rng.choice(steps_wt)) + 12 * int(rng.integers(0, 2))
                s.put(bubble(hz(m)), bar, step, 0.15, float(rng.uniform(-0.8, 0.8)), 0.8, "blips")
        for step in (0, 4):
            s.put(kick(rng, 0.5), bar, step, 0.3, group="kick")
        for step in (2, 6):
            s.put(zap(), bar, step, 0.17, 0.3 if step == 2 else -0.3, 0.6, "zap")
        for step in (1, 3, 5, 7):
            s.put(hat(rng, 0.035), bar, step, 0.12, 0.4, group="hat")
        if bar >= 8:  # beep-boop computer chatter under the last phrase
            tones = voice(ch, "C5")
            for i in range(16):
                m = tones[(i * 2 + bar) % 3] + 12 * ((i // 3) % 2)
                s.add(struck(hz(m), 0.07, SQUARE, 0.002, 30, lp=4000), bar * s.bar + i * s.step / 2, 0.06, -0.5, 0.4, "blips")
    play_melody(s, theremin, 0.125, 0.05, 0.8, legato=True)
    return s


# ------------------------------------------------------------------ zombie (themes starting "zombie")

ZOMBIE = dict(
    name="zombie",
    title="Shamble Shuffle",
    bpm=104,
    bars=12,
    key="C minor",
    scale="C D Eb F F# G Ab Bb B",
    swing=0.18,
    chords=["Cm", "Cm", "Fm", "Cm", "G7", "G7", "Cm", "Cm", "Ab", "G7", "Cm", "G7"],
    melody=[
        "C5 Eb5 G5:2 F#5 G5 Eb5:2",
        "C5:2 . G4 C5:2 .:2",
        "F5 Ab5 C6:2 B5 C6 Ab5:2",
        "G5:2 . Eb5 C5:2 .:2",
        "D5 F5 G5 B5 D6:2 B5:2",
        "F5:2 D5 B4 G4:2 .:2",
        "C5 D5 Eb5 F5 G5:2 Eb5:2",
        "C5:3 .:5",
        "Ab5 C6 Eb6:2 C6 Ab5 Eb5:2",
        "G5 B5 D6:2 B5 G5 D5:2",
        "Eb5 G5 C6:2 G5 Eb5 C5:2",
        "D5:2 F5:2 G5 F#5 G5 B4",
    ],
)


def zombie() -> Song:
    """Lurching oom-pah: xylophone "bones" tune, tuba, wheezy organ off-beats and a sliding trombone."""
    s = Song(**ZOMBIE, seed=104)
    rng = s.rng

    def trombone(f0: float, f1: float, dur: float) -> np.ndarray:
        d = dur + 0.08
        t = tvec(d)
        f = sweep(f0, f1, d, 1.4) * (1 + 0.006 * np.sin(TAU * 5 * t))
        env = np.sin(np.clip(t / 0.05, 0, 1) * np.pi / 2) ** 2 * np.clip((d - t) / 0.08, 0, 1)
        return lowpass(osc(f, _safe(max(f0, f1), BRASS)) * env, 1500) * env

    for bar in range(s.bars):
        ch = s.chord(bar)
        low = hz(root(ch, "C2"))
        s.put(tuba(low, 1.5 * s.step), bar, 0, 0.17, group="tuba")
        s.put(tuba(low * (1.5 if low < 82 else 0.75), 1.5 * s.step), bar, 4, 0.15, group="tuba")
        if bar % 4 == 3:
            s.put(tuba(low * 2 ** (-1 / 12) if bar != 11 else low * 2 ** (2 / 12), 0.8 * s.step), bar, 7, 0.12, group="tuba")
        for step in (2, 6):  # pah
            for i, m in enumerate(voice(ch, "G3")[:3]):
                x = sustain(hz(m) * (1 + 0.003 * (i - 1)), 0.7 * s.step, ORGAN, a=0.012, r=0.05, vib=0.006, vib_hz=6.5)
                s.put(x, bar, step, 0.085, -0.35 + 0.1 * i, 0.6, "organ")
        for step in (0, 4):
            s.put(kick(rng, 0.5), bar, step, 0.28, group="kick")
        for step in (2, 6):
            s.put(brush(rng), bar, step, 0.22, 0.2, 0.4, "perc")
        for step in (1, 3, 5, 7):
            s.put(hat(rng, 0.035), bar, step, 0.1, 0.4, group="perc")
        if bar % 4 == 1:  # rattling bones at the end of the bar
            for i, fr in enumerate((1900.0, 1500.0, 1700.0)):
                s.add(woodblock(fr), bar * s.bar + (6 + i * 2 / 3) * s.step, 0.17, 0.5 - 0.2 * i, 0.5, "perc")
    for bar, f0, f1 in ((3, "G3", "C3"), (7, "C3", "G3"), (7, "G3", "C3")):  # trombone slides answer the tune
        step = 4 if (bar, f0) != (7, "G3") else 6
        dur = (3.2 if bar == 3 else 1.7) * s.step
        s.put(trombone(hz(midi(f0)), hz(midi(f1)), dur), bar, step, 0.13, -0.25, 0.6, "trombone")
    play_melody(s, lambda f, d: mallet(f, d, 1.3, 12), 0.44, 0.1, 0.6, max_len=0.45, hold=0.12)
    play_melody(s, lambda f, d: sustain(f, d, (1, 0.2, 0.05), a=0.05, r=0.1, vib=0.014, vib_hz=5.0), 0.045, 0.35, 0.9, bars=range(8, 12), octave=1, hold=0.0, max_len=2.0)
    return s


# name -> builder, in sprite order (music.py puts its own "kitchen" tune first)
TUNES = {
    "plaza": plaza,
    "night": night,
    "east": east,
    "western": western,
    "spooky": spooky,
    "space": space,
    "sea": sea,
    "frost": frost,
    "lava": lava,
    "alien": alien,
    "zombie": zombie,
}
