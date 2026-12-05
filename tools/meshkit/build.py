#!/usr/bin/env python3
"""Builds the Order Up! procedural mesh kit.

    python3 tools/meshkit/build.py [--only Name,Name] [--uvs]

Writes assets/meshes/kit.glb (one node + mesh per kit item, all centred at the
origin, sized in studs) and assets/meshes/manifest.json. `--only` is a dry run
that just prints stats for the named meshes; `--uvs` adds planar TEXCOORD_0
(the kit is untextured, so UVs are off by default).
"""

from __future__ import annotations

import json
import math
import os
import struct
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import geo  # noqa: E402
from geo import (  # noqa: E402
    TAU,
    arc,
    bezier,
    extrude,
    extrude_holes,
    fillet,
    lathe,
    merge,
    outward,
    polar_loop,
    ring_between,
    rot_x,
    rounded_box,
    rounded_rect,
    smax,
    smin,
    sphere_fn,
    transform,
    tube,
)

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
OUT_DIR = os.path.join(ROOT, "assets", "meshes")

MESHES: dict[str, dict] = {}


def mesh(name: str, size, fallback: str, crease: float = 40.0):
    def deco(fn):
        MESHES[name] = {"size": list(size), "fallback": fallback, "fn": fn, "crease": crease}
        return fn

    return deco


def smoothstep(a, b, x):
    t = min(max((x - a) / (b - a), 0.0), 1.0)
    return t * t * (3 - 2 * t)


def catmull(points, per_seg: int = 4):
    """Catmull-Rom curve through 2D points (open)."""
    p = np.asarray(points, float)
    ext = np.concatenate([[2 * p[0] - p[1]], p, [2 * p[-1] - p[-2]]])
    out = []
    for i in range(1, len(ext) - 2):
        p0, p1, p2, p3 = ext[i - 1], ext[i], ext[i + 1], ext[i + 2]
        for k in range(per_seg):
            t = k / per_seg
            out.append(
                0.5
                * (
                    2 * p1
                    + (-p0 + p2) * t
                    + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t * t
                    + (-p0 + 3 * p1 - 3 * p2 + p3) * t**3
                )
            )
    out.append(p[-1])
    return np.array(out)


def deform(part, fn):
    v, f = part
    return fn(np.array(v, float)), f


# ==========================================================================
# Generic
# ==========================================================================


@mesh("RoundBox", (4, 4, 4), "Block")
def _round_box():
    return rounded_box(4, 4, 4, 0.45, m=3)


@mesh("RoundSlab", (4, 0.5, 4), "Block")
def _round_slab():
    return extrude(rounded_rect(4, 4, 0.4, seg=6), 0.5, 0.18, 0.18, seg=4, cap_rings=1)


@mesh("SoftCyl", (2, 2, 2), "Cylinder")
def _soft_cyl():
    prof = fillet([(0, -1), (1, -1), (1, 1), (0, 1)], [0, 0.25, 0.25, 0], seg=5)
    return lathe(prof, 24)


@mesh("SoftDisc", (2, 0.5, 2), "Cylinder")
def _soft_disc():
    prof = fillet([(0, -0.25), (1, -0.25), (1, 0.25), (0, 0.25)], [0, 0.2, 0.2, 0], seg=5)
    return lathe(prof, 24)


@mesh("Pill", (1, 2.5, 1), "Cylinder")
def _pill():
    prof = np.concatenate(
        [arc(0, -0.75, 0.5, -math.pi / 2, 0, 6), arc(0, 0.75, 0.5, 0, math.pi / 2, 6)]
    )
    return lathe(prof, 16)


@mesh("Dome", (2, 1, 2), "Ball")
def _dome():
    base = fillet([(0, 0), (1, 0), (1, 0.08)], [0, 0.08, 0], seg=3)
    t = np.linspace(0, math.pi / 2, 10)[1:]
    top = np.stack([np.cos(t), 0.08 + 0.92 * np.sin(t)], axis=1)
    return lathe(np.concatenate([base, top]), 24)


@mesh("Torus", (2, 0.5, 2), "Cylinder")
def _torus():
    prof = arc(0.75, 0, 0.25, 0, TAU, 10)[:-1]
    return lathe(prof, 28, closed_profile=True)


@mesh("Cone", (2, 2.4, 2), "Cylinder")
def _cone():
    pts = fillet([(0, 0), (1, 0), (0, 2.6), (-1, 0)], [0, 0.12, 0.2, 0], seg=6)
    keep = []
    for p in pts:
        if p[0] < -1e-9:
            break
        keep.append(p)
    last = keep[-1]
    if last[0] > 1e-6:
        keep.append((0.0, last[1]))
    else:
        keep[-1] = (0.0, last[1])
    return lathe(np.array(keep), 24)


@mesh("Blob", (4, 3.4, 4), "Ball", crease=50)
def _blob():
    spheres = [
        ((0.0, 0.15, 0.0), 1.35),
        ((1.05, -0.1, 0.25), 0.95),
        ((-0.95, 0.0, 0.45), 1.0),
        ((0.15, -0.1, -1.0), 0.95),
        ((-0.75, -0.15, -0.75), 0.85),
        ((0.45, 0.9, 0.15), 0.9),
        ((-0.45, 0.8, -0.2), 0.85),
        ((0.35, 0.0, 1.0), 0.9),
    ]

    def fn(d):
        r = np.zeros(len(d))
        for c, rad in spheres:
            c = np.array(c)
            b = d @ c
            disc = b * b - (c @ c - rad * rad)
            t = np.where(disc > 0, b + np.sqrt(np.maximum(disc, 0)), 0.0)
            r = smax(r, t, 0.28)
        p = d * r[:, None]
        floor = -0.85
        # soft floor: squash everything below it onto a gently domed base
        below = p[:, 1] < floor
        p[below, 1] = floor - 0.03 * (floor - p[below, 1])
        return p

    return sphere_fn(fn, n=14)


@mesh("Rock", (3, 2, 2.6), "Block", crease=45)
def _rock():
    rng = np.random.default_rng(11)
    planes = []
    for _ in range(11):
        n = rng.normal(size=3)
        n[1] = abs(n[1]) * 0.8 + 0.1
        n = n / np.linalg.norm(n)
        planes.append((n, rng.uniform(0.74, 0.95)))

    def fn(d):
        p = 3.2
        r = 1.0 / (np.abs(d) ** p).sum(axis=1) ** (1 / p)
        r = np.minimum(r, 1.12)
        for n, off in planes:
            dn = d @ n
            t = np.where(dn > 1e-3, off / np.maximum(dn, 1e-3), 9.0)
            r = smin(r, np.minimum(t, 9.0), 0.16)
        pos = d * r[:, None]
        pos[:, 1] = np.maximum(pos[:, 1], -0.5)
        return pos

    return sphere_fn(fn, n=10)


@mesh("RectRing", (3.4, 0.5, 3.4), "Block")
def _rect_ring():
    outer = rounded_rect(3.4, 3.4, 0.5, seg=6)
    inner = rounded_rect(2.8, 2.8, 0.2, seg=6)
    b, h = 0.4, 0.5
    prof = [(0, 0), (0, h - 0.12)]
    for k in range(1, 4):
        a = (math.pi / 2) * k / 3
        prof.append((b * (1 - math.cos(a)), h - 0.12 + 0.12 * math.sin(a)))
    for k in range(0, 4):
        a = (math.pi / 2) * k / 3
        prof.append((1 - b + b * math.sin(a), h - 0.12 + 0.12 * math.cos(a)))
    prof.append((1, 0))
    return ring_between(outer, inner, prof)


@mesh("Chevron", (1.6, 0.2, 1.4), "Block")
def _chevron():
    pts = [(0, -0.7), (0.8, 0.1), (0.8, 0.7), (0, -0.1), (-0.8, 0.7), (-0.8, 0.1)]
    loop = fillet(pts, [0.13, 0.13, 0.13, 0.1, 0.13, 0.13], seg=4, closed=True)
    return extrude(loop, 0.2, 0.07, 0.07, seg=3, cap_rings=1, centre=(0, -0.4))


@mesh("Star", (2, 2, 0.5), "Block")
def _star():
    pts, radii = [], []
    for k in range(10):
        a = math.pi / 2 + k * math.pi / 5
        r = 1.0 if k % 2 == 0 else 0.56
        pts.append((r * math.cos(a), r * math.sin(a)))
        radii.append(0.22 if k % 2 == 0 else 0.14)
    loop = fillet(pts, radii, seg=5, closed=True)
    part = extrude(loop, 0.5, 0.17, 0.17, seg=4, cap_rings=2)
    # outline plane XZ -> XY (tip up), extrusion along Z
    return transform(part, rot_x(-math.pi / 2))


# ==========================================================================
# Kitchenware
# ==========================================================================


@mesh("Plate", (2.4, 0.3, 2.4), "Cylinder")
def _plate():
    prof = fillet(
        [(0, 0), (0.7, 0), (1.2, 0.2), (1.2, 0.3), (0.8, 0.12), (0, 0.1)],
        [0, 0.06, 0.05, 0.05, 0.12, 0],
        seg=4,
    )
    return lathe(prof, 28)


@mesh("Bowl", (2.4, 1.1, 2.4), "Cylinder")
def _bowl():
    foot = fillet([(0, 0), (0.5, 0), (0.56, 0.1)], [0, 0.04, 0], seg=3)
    outer = bezier((0.56, 0.1), (1.05, 0.14), (1.2, 0.6), (1.2, 1.02), 8)[1:]
    lip = arc(1.12, 1.02, 0.08, 0, math.pi, 6)[1:]
    inner = bezier((1.04, 1.02), (1.04, 0.62), (0.92, 0.26), (0.45, 0.22), 8)[1:]
    prof = np.concatenate([foot, outer, lip, inner, [(0, 0.2)]])
    return lathe(prof, 28)


@mesh("Pan", (2.6, 0.6, 2.6), "Cylinder")
def _pan():
    a = fillet([(0, 0), (1.02, 0), (1.3, 0.53)], [0, 0.14, 0], seg=4)
    lip = arc(1.23, 0.53, 0.07, 0, math.pi, 6)[1:]
    b = fillet([(1.16, 0.53), (0.98, 0.15), (0, 0.15)], [0, 0.1, 0], seg=4)[1:]
    return lathe(np.concatenate([a, lip, b]), 28)


@mesh("PanHandle", (0.4, 0.3, 1.8), "Block")
def _pan_handle():
    prof = np.concatenate(
        [arc(0, -0.7, 0.2, -math.pi / 2, 0, 5), arc(0, 0.7, 0.2, 0, math.pi / 2, 5)]
    )
    return transform(lathe(prof, 12), rot_x(math.pi / 2))


@mesh("Pot", (3.3, 1.8, 2.6), "Cylinder")
def _pot():
    prof = fillet(
        [
            (0, 0),
            (1.2, 0),
            (1.22, 1.6),
            (1.3, 1.66),
            (1.3, 1.74),
            (1.24, 1.8),
            (1.14, 1.8),
            (1.08, 1.72),
            (1.08, 0.2),
            (0, 0.2),
        ],
        [0, 0.25, 0.05, 0.04, 0.05, 0.05, 0.04, 0.05, 0.15, 0],
        seg=4,
    )
    parts = [lathe(prof, 28)]
    for sx in (1.0, -1.0):
        curve = bezier((1.12, -0.42), (1.66, -0.42), (1.66, 0.42), (1.12, 0.42), 10)
        path = np.stack([curve[:, 0] * sx, np.full(len(curve), 1.3), curve[:, 1]], axis=1)
        parts.append(tube(path, 0.13, ring_seg=8, cap_seg=2))
    return merge(*parts)


@mesh("Board", (2.8, 0.3, 2.0), "Block")
def _board():
    outer = rounded_rect(2.8, 2.0, 0.32, seg=5)
    t = np.linspace(0, TAU, 14, endpoint=False)
    hole = np.stack([-1.02 + 0.17 * np.cos(t), 0.17 * np.sin(t)], axis=1)
    return extrude_holes(outer, [hole], 0.3, r_edge=0.08, seg=3)


@mesh("KnifeBlade", (0.12, 0.7, 1.6), "Block")
def _knife_blade():
    # outline in (z, y); spine on top, edge down, tip toward -Z
    pts = [(0.8, 0.35), (-0.5, 0.35), (-0.8, 0.2), (-0.3, -0.35), (0.8, -0.35)]
    loop = fillet(pts, [0.05, 0.16, 0.06, 0.5, 0.06], seg=6, closed=True)
    part = extrude(loop, 0.12, 0.035, 0.035, seg=2, cap_rings=1, centre=(0.1, 0.0))
    # sweep space (a, h, b) -> (X = h, Y = b, Z = a)
    m = np.array([[0, 1, 0], [0, 0, 1], [1, 0, 0]], float)
    return transform(part, m)


@mesh("KnifeHandle", (0.25, 0.35, 0.9), "Block")
def _knife_handle():
    return rounded_box(0.25, 0.35, 0.9, 0.11, m=3)


@mesh("Faucet", (0.5, 1.6, 1.3), "Block")
def _faucet():
    base_prof = fillet([(0, 0), (0.25, 0), (0.25, 0.22), (0, 0.22)], [0, 0.04, 0.08, 0], seg=3)
    base = transform(lathe(base_prof, 16), t=(0, 0, 0.4))
    rad, y0 = 0.45, 1.0
    path = [(0, 0.12, 0.4), (0, 0.6, 0.4), (0, y0, 0.4)]
    for k in range(1, 11):
        a = math.pi * k / 10
        path.append((0, y0 + rad * math.sin(a), 0.4 - rad + rad * math.cos(a)))
    path.append((0, y0 - 0.16, 0.4 - 2 * rad))
    stem = tube(np.array(path), 0.13, ring_seg=10, cap_seg=2)
    collar_prof = fillet([(0, 0), (0.18, 0), (0.18, 0.14), (0, 0.14)], [0, 0.05, 0.05, 0], seg=3)
    collar = transform(lathe(collar_prof, 14), t=(0, y0 - 0.3, 0.4 - 2 * rad))
    return merge(base, stem, collar)


@mesh("Bell", (1.2, 0.8, 1.2), "Ball")
def _bell():
    base = fillet(
        [(0, 0), (0.6, 0), (0.6, 0.09), (0.5, 0.13), (0.5, 0.3)], [0, 0.03, 0.03, 0.04, 0], seg=3
    )
    t = np.linspace(0, math.pi / 2, 9)[1:]
    dome = np.stack([0.5 * np.cos(t), 0.3 + 0.5 * np.sin(t)], axis=1)
    return lathe(np.concatenate([base, dome]), 24)


@mesh("Bin", (2.8, 3.0, 2.8), "Cylinder")
def _bin():
    prof = fillet(
        [
            (0, 0),
            (1.1, 0),
            (1.33, 2.8),
            (1.4, 2.85),
            (1.4, 2.95),
            (1.34, 3.0),
            (1.25, 3.0),
            (1.2, 2.92),
            (1.0, 0.2),
            (0, 0.2),
        ],
        [0, 0.22, 0.04, 0.04, 0.05, 0.05, 0.04, 0.04, 0.15, 0],
        seg=4,
    )
    return lathe(prof, 24)


@mesh("ChefHat", (1.7, 1.5, 1.7), "Cylinder", crease=50)
def _chef_hat():
    band = [(0, 0), (0.62, 0), (0.62, 0.25), (0.62, 0.5), (0.57, 0.53)]
    puff = bezier((0.57, 0.53), (0.98, 0.55), (0.98, 1.22), (0.62, 1.42), 12)[1:]
    top = bezier((0.62, 1.42), (0.45, 1.52), (0.2, 1.5), (0, 1.5), 5)[1:]
    prof = np.concatenate([band, puff, top])
    y_lo, y_hi = 0.53, 1.5

    def mod(th, r, y, j):
        if y <= y_lo or r < 1e-6:
            return r, y
        env = math.sin(math.pi * min((y - y_lo) / (y_hi - y_lo), 1.0)) ** 0.6
        # fade pleats toward the crown centre
        env *= smoothstep(0.0, 0.45, r)
        return r * (1 + 0.055 * math.cos(10 * th) * env), y

    return lathe(prof, 40, mod=mod)


@mesh("Crate", (3.6, 1.2, 3.6), "Block")
def _crate():
    loop = rounded_rect(3.6, 3.6, 0.45, seg=5)
    prof = fillet(
        [
            (0.4, 0),
            (0, 0),
            (0, 0.36),
            (0.07, 0.40),
            (0, 0.44),
            (0, 0.76),
            (0.07, 0.80),
            (0, 0.84),
            (0, 1.2),
            (0.32, 1.2),
            (0.32, 0.2),
        ],
        [0, 0.1, 0, 0, 0, 0, 0, 0, 0.1, 0.08, 0],
        seg=3,
    )
    return geo.sweep_loop(loop, prof, cap_start="rings", cap_end="rings", cap_rings=1)


# ==========================================================================
# Food
# ==========================================================================


@mesh("Tomato", (1.3, 1.1, 1.3), "Ball", crease=60)
def _tomato():
    t = np.linspace(-math.pi / 2, math.pi / 2, 15)
    prof = np.stack([0.65 * np.cos(t), 0.5 * np.sin(t)], axis=1)
    prof[0, 0] = prof[-1, 0] = 0.0

    def mod(th, r, y, j):
        top = smoothstep(-0.3, 0.45, y)
        lobe = math.cos(5 * th)
        r2 = r * (1 + 0.042 * lobe * (0.35 + 0.65 * top))
        y2 = y
        if y > 0:
            y2 -= 0.2 * math.exp(-((r / 0.24) ** 2))
            y2 += 0.025 * lobe * top * (r / 0.65)
        return r2, y2

    return lathe(prof, 30, mod=mod)


@mesh("TomatoCap", (0.7, 0.15, 0.7), "Cylinder", crease=60)
def _tomato_cap():
    pts, radii = [], []
    for k in range(10):
        a = math.pi / 2 + k * math.pi / 5
        r = 0.35 if k % 2 == 0 else 0.13
        pts.append((r * math.cos(a), r * math.sin(a)))
        radii.append(0.035 if k % 2 == 0 else 0.05)
    loop = fillet(pts, radii, seg=3, closed=True)
    leaf = extrude(loop, 0.05, 0.022, 0.022, seg=2, cap_rings=3)

    def droop(v):
        rr = np.hypot(v[:, 0], v[:, 2])
        v[:, 1] -= 0.75 * rr * rr
        return v

    leaf = deform(leaf, droop)
    nub_prof = fillet([(0, 0), (0.07, 0), (0.06, 0.1), (0, 0.1)], [0, 0, 0.03, 0], seg=3)
    nub = transform(lathe(nub_prof, 8), t=(0, 0.02, 0))
    return merge(leaf, nub)


@mesh("Lettuce", (1.5, 1.3, 1.5), "Ball", crease=75)
def _lettuce():
    # a head of leaf lettuce: three nested ruffled leaf cups around a heart,
    # so it reads as a rosette from the top-down game camera
    cup = np.array(
        [
            (0.0, 0.0),
            (0.3, 0.03),
            (0.56, 0.28),
            (0.7, 0.66),
            (0.72, 0.82),
            (0.63, 0.74),
            (0.5, 0.36),
            (0.26, 0.17),
            (0.0, 0.14),
        ]
    )

    def leaf_cup(scale, waves, phase, y_off, tall):
        def mod(th, r, y, j):
            w = smoothstep(0.1, 0.8, y / 0.82) * min(r / 0.3, 1.0)
            r2 = r * (1 + 0.11 * math.sin(waves * th + phase) * w)
            y2 = y + 0.08 * math.sin(waves * th + phase + 1.3) * w
            return r2 * scale, y2 * tall + y_off

        return lathe(cup, 32, mod=mod)

    parts = [
        leaf_cup(1.0, 6, 0.0, 0.0, 1.0),
        leaf_cup(0.76, 5, 1.1, 0.12, 1.06),
        leaf_cup(0.5, 4, 2.3, 0.24, 1.12),
    ]
    t = np.linspace(-math.pi / 2, math.pi / 2, 8)
    heart = np.stack([0.27 * np.cos(t), 0.72 + 0.34 * np.sin(t)], axis=1)
    heart[0, 0] = heart[-1, 0] = 0.0
    parts.append(lathe(heart, 14))
    return merge(*parts)


@mesh("LettuceLeaf", (1.7, 0.25, 1.7), "Cylinder", crease=70)
def _lettuce_leaf():
    loop = polar_loop(lambda th: 0.85 * (1 + 0.07 * math.sin(9 * th)), 54)
    leaf = extrude(loop, 0.07, 0.03, 0.03, seg=2, cap_rings=5)

    def ruffle(v):
        rr = np.hypot(v[:, 0], v[:, 2])
        th = np.arctan2(v[:, 2], v[:, 0])
        s = np.clip(rr / 0.85, 0, 1.1)
        v[:, 1] += 0.085 * s**2.2 * np.sin(6 * th + 0.4) + 0.05 * (1 - s * s)
        return v

    return deform(leaf, ruffle)


@mesh("BunTop", (1.7, 0.8, 1.7), "Ball")
def _bun_top():
    base = fillet([(0, 0), (0.74, 0), (0.85, 0.2)], [0, 0.1, 0], seg=4)
    dome = bezier((0.85, 0.2), (0.9, 0.55), (0.52, 0.8), (0, 0.8), 12)[1:]
    return lathe(np.concatenate([base, dome]), 28)


@mesh("Patty", (1.6, 0.35, 1.6), "Cylinder")
def _patty():
    loop = polar_loop(
        lambda th: 0.8 * (1 + 0.02 * math.sin(3 * th + 0.5) + 0.015 * math.sin(7 * th + 1.3)), 40
    )
    part = extrude(loop, 0.35, 0.15, 0.15, seg=4, cap_rings=3)

    def lumpy(v):
        top = v[:, 1] > 0.3
        v[top, 1] += 0.018 * np.sin(4.2 * v[top, 0] + 1.0) * np.cos(3.7 * v[top, 2])
        return v

    return deform(part, lumpy)


@mesh("CheeseWedge", (1.3, 0.8, 1.1), "Block")
def _cheese_wedge():
    pts = [(0, -0.55), (0.65, 0.55), (-0.65, 0.55)]
    loop = fillet(pts, [0.1, 0.15, 0.15], seg=4, closed=True)
    return extrude(loop, 0.8, 0.1, 0.1, seg=3, cap_rings=1, centre=(0, 0.15))


@mesh("CheeseSlice", (1.75, 0.14, 1.75), "Block", crease=60)
def _cheese_slice():
    loop = rounded_rect(1.75, 1.75, 0.22, seg=4)
    loop = geo.resample_closed(loop, 48)
    part = extrude(loop, 0.07, 0.03, 0.03, seg=2, cap_rings=6)

    def droop(v):
        rr = np.hypot(v[:, 0], v[:, 2])
        v[:, 1] -= 0.48 * np.maximum(rr - 0.6, 0.0) ** 2
        return v

    return deform(part, droop)


@mesh("MushroomCap", (1.3, 0.75, 1.3), "Ball")
def _mushroom_cap():
    under = fillet([(0, 0.16), (0.42, 0.14), (0.6, 0.0), (0.65, 0.12)], [0, 0.15, 0.06, 0], seg=4)
    dome = bezier((0.65, 0.12), (0.67, 0.5), (0.4, 0.75), (0, 0.75), 10)[1:]
    return lathe(np.concatenate([under, dome]), 24)


@mesh("MushroomSlice", (0.9, 0.15, 1.0), "Block")
def _mushroom_slice():
    cap = arc(0, -0.05, 0.45, math.pi, TAU, 12)
    pts = [tuple(p) for p in cap] + [(0.17, 0.02), (0.15, 0.45), (-0.15, 0.45), (-0.17, 0.02)]
    radii = [0.07] + [0.0] * (len(cap) - 2) + [0.07] + [0.06, 0.1, 0.1, 0.06]
    loop = fillet(pts, radii, seg=3, closed=True)
    return extrude(loop, 0.15, 0.05, 0.05, seg=3, cap_rings=1, centre=(0, -0.12))


@mesh("NoodleNest", (1.6, 0.7, 1.6), "Cylinder", crease=80)
def _noodle_nest():
    rings = [
        (0.66, 0.10, 5, 0.07, 0.0),
        (0.54, 0.21, 4, 0.09, 0.7),
        (0.42, 0.33, 5, 0.09, 1.9),
        (0.29, 0.45, 3, 0.09, 0.3),
        (0.15, 0.55, 3, 0.05, 2.2),
    ]
    parts = []
    n = 32
    for big_r, y0, waves, amp, phase in rings:
        t = np.linspace(0, TAU, n, endpoint=False)
        r = big_r + amp * np.sin(waves * t + phase)
        y = y0 + 0.045 * np.sin((waves + 1) * t + phase * 1.7)
        path = np.stack([r * np.cos(t), y, r * np.sin(t)], axis=1)
        parts.append(tube(path, 0.088, ring_seg=6, closed=True))
    tt = np.linspace(0, math.pi / 2, 6)
    base_prof = np.concatenate([[(0, 0.02)], np.stack([0.6 * np.cos(tt), 0.02 + 0.42 * np.sin(tt)], 1)])
    parts.append(lathe(base_prof, 14))
    return merge(*parts)


def _egg_part(seg=20, rows=15):
    t = np.linspace(0, math.pi, rows)
    prof = np.stack([0.45 * np.sin(t) * (1 + 0.18 * np.cos(t)), -0.575 * np.cos(t)], axis=1)
    prof[0, 0] = prof[-1, 0] = 0.0
    return lathe(prof, seg)


@mesh("Egg", (0.9, 1.15, 0.9), "Ball", crease=80)
def _egg():
    return _egg_part()


@mesh("EggHalf", (0.9, 0.45, 1.15), "Ball", crease=50)
def _egg_half():
    v, f = transform(_egg_part(seg=24, rows=15), rot_x(math.pi / 2))
    v = np.array(v)
    v[:, 1] = np.minimum(v[:, 1], 0.0)
    return v, f


@mesh("Tortilla", (2.0, 0.12, 2.0), "Cylinder", crease=60)
def _tortilla():
    loop = polar_loop(
        lambda th: 1 + 0.025 * math.sin(5 * th + 0.4) + 0.018 * math.sin(8 * th + 1.2), 48
    )
    part = extrude(loop, 0.1, 0.045, 0.045, seg=3, cap_rings=4)

    def wave(v):
        rr = np.hypot(v[:, 0], v[:, 2])
        th = np.arctan2(v[:, 2], v[:, 0])
        v[:, 1] += 0.012 * np.sin(3 * th) * rr * rr
        return v

    return deform(part, wave)


@mesh("Steak", (1.6, 0.4, 1.2), "Block")
def _steak():
    def r(th):
        d = (th - math.pi / 2 + math.pi) % TAU - math.pi
        return 1 - 0.26 * math.exp(-((d / 0.55) ** 2)) + 0.05 * math.sin(2 * th + 0.6)

    t = np.linspace(0, TAU, 44, endpoint=False)
    rr = np.array([r(x) for x in t])
    loop = np.stack([0.8 * rr * np.cos(t), 0.6 * rr * np.sin(t)], axis=1)
    return extrude(loop, 0.4, 0.15, 0.15, seg=4, cap_rings=2, centre=(0, -0.05))


@mesh("Pepper", (1.2, 1.3, 1.2), "Ball", crease=70)
def _pepper():
    prof = catmull(
        [
            (0.0, 0.05),
            (0.24, 0.0),
            (0.42, 0.14),
            (0.5, 0.5),
            (0.6, 0.92),
            (0.55, 1.17),
            (0.34, 1.3),
            (0.0, 1.24),
        ],
        per_seg=3,
    )
    prof[0, 0] = prof[-1, 0] = 0.0
    prof[:, 0] = np.maximum(prof[:, 0], 0.0)

    def mod(th, r, y, j):
        if r < 1e-6:
            return r, y - (0.16 if y > 1.0 else 0.0)
        lobe = math.cos(4 * th)
        r2 = r * (1 + (0.065 + 0.04 * smoothstep(0.7, 1.0, y)) * lobe)
        y2 = y
        bottom = 1 - smoothstep(0.0, 0.45, y)
        y2 -= 0.07 * lobe * bottom * min(r / 0.42, 1.0)
        if y > 0.9:
            y2 -= 0.2 * math.exp(-((r / 0.2) ** 2))
            y2 += 0.035 * lobe * min(r / 0.5, 1.0)
        return r2, y2

    return lathe(prof, 32, mod=mod)


@mesh("PepperRing", (1.1, 0.2, 1.1), "Cylinder")
def _pepper_ring():
    outer = polar_loop(lambda th: 0.55 * (1 + 0.10 * math.cos(4 * th)), 40)
    inner = polar_loop(lambda th: 0.37 * (1 + 0.13 * math.cos(4 * th)), 40)
    w = 0.17
    rect = fillet([(0, 0), (w, 0), (w, 0.2), (0, 0.2)], 0.06, seg=3, closed=True)
    prof = np.stack([rect[:, 0] / w, rect[:, 1]], axis=1)
    return ring_between(outer, inner, prof)


# ==========================================================================
# Decor
# ==========================================================================


@mesh("Cactus", (1.8, 3.2, 0.9), "Cylinder", crease=60)
def _cactus():
    body = fillet([(0, 0), (0.43, 0), (0.43, 2.77)], [0, 0.08, 0], seg=3)
    cap = arc(0, 2.77, 0.43, 0, math.pi / 2, 6)[1:]
    prof = np.concatenate([body, cap])
    prof[-1, 0] = 0.0

    def ribs(th, r, y, j):
        if r < 0.05:
            return r, y
        return r * (1 + 0.05 * math.cos(8 * th) * min(r / 0.43, 1.0)), y

    parts = [lathe(prof, 32, mod=ribs)]
    for pts, rad in (
        ([(-0.25, 1.15), (-0.78, 1.15), (-0.78, 2.15)], 0.25),
        ([(0.25, 1.75), (0.74, 1.75), (0.74, 2.65)], 0.23),
    ):
        p2 = fillet(pts, [0, 0.3, 0], seg=5)
        path = np.stack([p2[:, 0], p2[:, 1], np.zeros(len(p2))], axis=1)
        parts.append(tube(path, rad, ring_seg=10, cap_seg=3))
    return merge(*parts)


@mesh("Lantern", (1.4, 1.8, 1.4), "Ball", crease=62)
def _lantern():
    prof = [(0, 0), (0.22, 0), (0.22, 0.13)]
    n = 42
    for k in range(n + 1):
        s = k / n
        y = 0.14 + 1.52 * s
        r = 0.23 + 0.47 * math.sin(math.pi * s) ** 0.7
        r += 0.016 * math.cos(TAU * 7 * s) * math.sin(math.pi * s) ** 0.6
        prof.append((r, y))
    prof += [(0.22, 1.67), (0.22, 1.8), (0, 1.8)]
    return lathe(np.array(prof), 18)


# ==========================================================================
# GLB writer
# ==========================================================================


def write_glb(
    path: str, items: list[tuple[str, np.ndarray, np.ndarray, np.ndarray]], uvs: bool = False
):
    bin_chunks: list[bytes] = []
    offset = 0
    buffer_views, accessors, meshes, nodes = [], [], [], []

    def add_view(data: bytes, target: int) -> int:
        nonlocal offset
        pad = (-len(data)) % 4
        bin_chunks.append(data + b"\x00" * pad)
        buffer_views.append(
            {"buffer": 0, "byteOffset": offset, "byteLength": len(data), "target": target}
        )
        offset += len(data) + pad
        return len(buffer_views) - 1

    for name, v, n, f in items:
        vb = add_view(v.astype("<f4").tobytes(), 34962)
        nb = add_view(n.astype("<f4").tobytes(), 34962)
        if len(v) < 65536:
            ib = add_view(f.astype("<u2").tobytes(), 34963)
            comp = 5123
        else:
            ib = add_view(f.astype("<u4").tobytes(), 34963)
            comp = 5125
        base = len(accessors)
        accessors.append(
            {
                "bufferView": vb,
                "componentType": 5126,
                "count": len(v),
                "type": "VEC3",
                "min": [float(x) for x in v.min(axis=0)],
                "max": [float(x) for x in v.max(axis=0)],
            }
        )
        accessors.append({"bufferView": nb, "componentType": 5126, "count": len(n), "type": "VEC3"})
        accessors.append(
            {"bufferView": ib, "componentType": comp, "count": int(f.size), "type": "SCALAR"}
        )
        attributes = {"POSITION": base, "NORMAL": base + 1}
        if uvs:
            # simple planar (top-down) projection; the kit is untextured
            lo, hi = v.min(axis=0), v.max(axis=0)
            ext = np.maximum(hi - lo, 1e-6)
            uv = np.stack([(v[:, 0] - lo[0]) / ext[0], (v[:, 2] - lo[2]) / ext[2]], axis=1)
            ub = add_view(uv.astype("<f4").tobytes(), 34962)
            accessors.append(
                {"bufferView": ub, "componentType": 5126, "count": len(uv), "type": "VEC2"}
            )
            attributes["TEXCOORD_0"] = len(accessors) - 1
        meshes.append(
            {
                "name": name,
                "primitives": [
                    {"attributes": attributes, "indices": base + 2, "material": 0, "mode": 4}
                ],
            }
        )
        nodes.append({"name": name, "mesh": len(meshes) - 1})

    gltf = {
        "asset": {"version": "2.0", "generator": "order-up meshkit"},
        "scene": 0,
        "scenes": [{"name": "Kit", "nodes": list(range(len(nodes)))}],
        "nodes": nodes,
        "meshes": meshes,
        "materials": [
            {
                "name": "KitDefault",
                "pbrMetallicRoughness": {
                    "baseColorFactor": [1, 1, 1, 1],
                    "metallicFactor": 0.0,
                    "roughnessFactor": 0.8,
                },
            }
        ],
        "accessors": accessors,
        "bufferViews": buffer_views,
        "buffers": [{"byteLength": offset}],
    }
    js = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
    js += b" " * ((-len(js)) % 4)
    bin_data = b"".join(bin_chunks)
    total = 12 + 8 + len(js) + 8 + len(bin_data)
    with open(path, "wb") as fh:
        fh.write(struct.pack("<4sII", b"glTF", 2, total))
        fh.write(struct.pack("<I4s", len(js), b"JSON"))
        fh.write(js)
        fh.write(struct.pack("<I4s", len(bin_data), b"BIN\x00"))
        fh.write(bin_data)


def main():
    only = None
    uvs = "--uvs" in sys.argv
    for i, a in enumerate(sys.argv):
        if a == "--only":
            only = set(sys.argv[i + 1].split(","))
    os.makedirs(OUT_DIR, exist_ok=True)
    items, manifest = [], {}
    problems = []
    for name, spec in MESHES.items():
        if only and name not in only:
            continue
        raw = spec["fn"]()
        v, n, f = geo.finish(raw, spec["size"], spec["crease"])
        ext = v.max(axis=0) - v.min(axis=0)
        ctr = (v.max(axis=0) + v.min(axis=0)) / 2
        size_err = float(np.max(np.abs(ext - np.array(spec["size"])) / np.array(spec["size"])))
        boundary, nonman = geo.edge_report(v, f)
        vol = geo.signed_volume(v.astype(float), f.astype(np.int64))
        # the fit is a non-uniform scale, so also report how much the authored
        # proportions were stretched
        rv, _ = geo.weld(*raw)
        rext = rv.max(axis=0) - rv.min(axis=0)
        stretch = (np.array(spec["size"]) / rext)
        stretch = stretch / stretch.mean()
        flags = []
        if len(f) > 2500:
            flags.append("TRIS>2500")
        if size_err > 0.01 or np.max(np.abs(ctr)) > 1e-3:
            flags.append("BBOX")
        if boundary:
            flags.append(f"open:{boundary}")
        if nonman:
            flags.append(f"nonmanifold:{nonman}")
        if vol <= 0:
            flags.append("INSIDE-OUT")
        if np.max(np.abs(stretch - 1)) > 0.08:
            flags.append("stretch:" + ",".join(f"{s:.2f}" for s in stretch))
        if not np.all(np.isfinite(v)) or not np.all(np.isfinite(n)):
            flags.append("NAN")
        print(
            f"{name:14s} tris={len(f):5d} verts={len(v):5d} "
            f"size=({ext[0]:.3f},{ext[1]:.3f},{ext[2]:.3f}) {' '.join(flags)}"
        )
        if flags:
            problems.append((name, flags))
        items.append((name, v, n, f))
        # area-weighted surface centroid relative to the bbox centre: a cheap
        # fingerprint for checking import orientation of asymmetric meshes
        ta, tb, tc = v[f[:, 0]], v[f[:, 1]], v[f[:, 2]]
        area = np.linalg.norm(np.cross(tb - ta, tc - ta), axis=1)
        centroid = ((ta + tb + tc) / 3 * area[:, None]).sum(axis=0) / area.sum()
        manifest[name] = {
            "size": [float(s) for s in spec["size"]],
            "tris": int(len(f)),
            "fallback": spec["fallback"],
            "centroid": [round(float(c), 3) for c in centroid],
        }
    if only:
        print("partial build (--only): not writing kit.glb / manifest.json")
        return
    glb_path = os.path.join(OUT_DIR, "kit.glb")
    write_glb(glb_path, items, uvs=uvs)
    # Roblox turns glTF scenes half a turn about Y on import (glTF faces +Z, Roblox
    # faces -Z). kit.glb stays in game coordinates for the local previewer; the copy
    # that gets uploaded is pre-turned so the imported MeshParts match it again.
    # tools/fetch_meshkit.py verifies the result with raycasts.
    turn = np.array([-1.0, 1.0, -1.0])
    write_glb(
        os.path.join(OUT_DIR, "kit_roblox.glb"),
        [(name, v * turn, n * turn, f) for name, v, n, f in items],
        uvs=uvs,
    )
    with open(os.path.join(OUT_DIR, "manifest.json"), "w") as fh:
        json.dump(manifest, fh, indent=2)
        fh.write("\n")
    total_tris = sum(m["tris"] for m in manifest.values())
    print(
        f"\nwrote {glb_path} ({os.path.getsize(glb_path) / 1024:.0f} KB), "
        f"{len(items)} meshes, {total_tris} tris"
    )
    if problems:
        print("flags:")
        for name, flags in problems:
            print(f"  {name}: {' '.join(flags)}")


if __name__ == "__main__":
    main()
