"""Tiny procedural-geometry toolkit for the Order Up! mesh kit.

Everything works on raw (vertices, faces) numpy arrays. Generators may emit
duplicate / degenerate geometry freely; `finish()` welds, orients, fits the
bounding box to the design size and computes crease-aware smooth normals.

Coordinates are Roblox studs, Y up, "front" is -Z.
"""

from __future__ import annotations

import math

import numpy as np

TAU = 2.0 * math.pi


# --------------------------------------------------------------------------
# basic helpers
# --------------------------------------------------------------------------


def _norm(a: np.ndarray, axis: int = -1) -> np.ndarray:
    length = np.linalg.norm(a, axis=axis, keepdims=True)
    return a / np.maximum(length, 1e-12)


def merge(*parts):
    """Concatenate (v, f) pairs into one (v, f)."""
    vs, fs, off = [], [], 0
    for v, f in parts:
        v = np.asarray(v, float).reshape(-1, 3)
        f = np.asarray(f, np.int64).reshape(-1, 3)
        vs.append(v)
        fs.append(f + off)
        off += len(v)
    return np.concatenate(vs), np.concatenate(fs)


def weld(v, f, tol: float = 1e-5):
    key = np.round(np.asarray(v) / tol).astype(np.int64)
    _, first, inv = np.unique(key, axis=0, return_index=True, return_inverse=True)
    inv = inv.reshape(-1)
    v2 = np.asarray(v)[first]
    f2 = inv[np.asarray(f)]
    ok = (f2[:, 0] != f2[:, 1]) & (f2[:, 1] != f2[:, 2]) & (f2[:, 0] != f2[:, 2])
    f2 = f2[ok]
    a, b, c = v2[f2[:, 0]], v2[f2[:, 1]], v2[f2[:, 2]]
    area = np.linalg.norm(np.cross(b - a, c - a), axis=1)
    f2 = f2[area > 1e-10]
    used = np.unique(f2)
    remap = -np.ones(len(v2), np.int64)
    remap[used] = np.arange(len(used))
    return v2[used], remap[f2]


def signed_volume(v, f) -> float:
    a, b, c = v[f[:, 0]], v[f[:, 1]], v[f[:, 2]]
    return float(np.einsum("ij,ij->i", a, np.cross(b, c)).sum() / 6.0)


def outward(v, f):
    """Flip winding so a closed shell has outward (CCW) faces."""
    v = np.asarray(v, float).reshape(-1, 3)
    f = np.asarray(f, np.int64).reshape(-1, 3)
    centred = v - v.mean(axis=0)
    if signed_volume(centred, f) < 0:
        f = f[:, ::-1].copy()
    return v, f


def transform(part, m=None, t=None):
    v, f = part
    v = np.asarray(v, float)
    if m is not None:
        m = np.asarray(m, float)
        v = v @ m.T
        if np.linalg.det(m) < 0:
            f = np.asarray(f)[:, ::-1]
    if t is not None:
        v = v + np.asarray(t, float)
    return v, np.asarray(f)


def rot_x(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[1, 0, 0], [0, c, -s], [0, s, c]], float)


def rot_y(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]], float)


def rot_z(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]], float)


def scale(sx, sy=None, sz=None):
    if sy is None:
        sy = sz = sx
    return np.diag([sx, sy, sz]).astype(float)


def grid_faces(nu: int, nv: int, wrap_u: bool, wrap_v: bool) -> np.ndarray:
    """Quads (as two tris) over a vertex grid indexed i * nv + j."""
    iu = nu if wrap_u else nu - 1
    jv = nv if wrap_v else nv - 1
    faces = []
    for i in range(iu):
        i1 = (i + 1) % nu
        for j in range(jv):
            j1 = (j + 1) % nv
            a, b, c, d = i * nv + j, i1 * nv + j, i1 * nv + j1, i * nv + j1
            faces.append((a, b, c))
            faces.append((a, c, d))
    return np.array(faces, np.int64)


# --------------------------------------------------------------------------
# 2D curve helpers (profiles and outlines)
# --------------------------------------------------------------------------


def arc(cx, cy, r, a0, a1, n):
    """n+1 points on a circular arc (angles in radians)."""
    t = np.linspace(a0, a1, n + 1)
    return np.stack([cx + r * np.cos(t), cy + r * np.sin(t)], axis=1)


def bezier(p0, p1, p2, p3, n):
    t = np.linspace(0.0, 1.0, n + 1)[:, None]
    p0, p1, p2, p3 = (np.asarray(p, float) for p in (p0, p1, p2, p3))
    return (
        (1 - t) ** 3 * p0
        + 3 * (1 - t) ** 2 * t * p1
        + 3 * (1 - t) * t**2 * p2
        + t**3 * p3
    )


def fillet(points, radii, seg: int = 5, closed: bool = False):
    """Round the corners of a 2D polyline.

    radii: scalar or per-point list (0 keeps the corner sharp). For open
    polylines the first / last point are never rounded.
    """
    pts = np.asarray(points, float)
    n = len(pts)
    if np.isscalar(radii):
        radii = [radii] * n
    out = []
    for i in range(n):
        p = pts[i]
        r = radii[i]
        if (not closed and (i == 0 or i == n - 1)) or r <= 0:
            out.append(p)
            continue
        a = pts[(i - 1) % n]
        b = pts[(i + 1) % n]
        d1, d2 = a - p, b - p
        l1, l2 = np.linalg.norm(d1), np.linalg.norm(d2)
        d1, d2 = d1 / l1, d2 / l2
        cosang = float(np.clip(np.dot(d1, d2), -1, 1))
        ang = math.acos(cosang)
        if ang > math.pi - 1e-3 or ang < 1e-3:
            out.append(p)
            continue
        t = r / math.tan(ang / 2)
        tmax = 0.48 * min(l1, l2)
        if t > tmax:
            t = tmax
            r = t * math.tan(ang / 2)
        centre = p + _norm(d1 + d2) * (r / math.sin(ang / 2))
        s, e = p + d1 * t, p + d2 * t
        a0 = math.atan2(s[1] - centre[1], s[0] - centre[0])
        a1 = math.atan2(e[1] - centre[1], e[0] - centre[0])
        da = a1 - a0
        while da > math.pi:
            da -= TAU
        while da < -math.pi:
            da += TAU
        steps = max(2, int(math.ceil(seg * abs(da) / (math.pi / 2))))
        for k in range(steps + 1):
            aa = a0 + da * k / steps
            out.append(centre + r * np.array([math.cos(aa), math.sin(aa)]))
    return np.array(out)


def rounded_rect(w, d, r, seg: int = 6):
    """CCW rounded rectangle outline centred at origin, (N, 2)."""
    hw, hd = w / 2, d / 2
    r = min(r, hw, hd)
    pts = []
    for cx, cy, a0 in (
        (hw - r, hd - r, 0.0),
        (-hw + r, hd - r, math.pi / 2),
        (-hw + r, -hd + r, math.pi),
        (hw - r, -hd + r, 1.5 * math.pi),
    ):
        pts.extend(arc(cx, cy, r, a0, a0 + math.pi / 2, seg))
    return np.array(pts)


def polar_loop(fn, n: int):
    """CCW closed loop from r = fn(theta)."""
    t = np.linspace(0, TAU, n, endpoint=False)
    r = np.array([fn(x) for x in t])
    return np.stack([r * np.cos(t), r * np.sin(t)], axis=1)


def resample_closed(loop, n: int):
    """Resample a closed 2D loop to n points evenly by arc length."""
    pts = np.asarray(loop, float)
    nxt = np.roll(pts, -1, axis=0)
    seg = np.linalg.norm(nxt - pts, axis=1)
    cum = np.concatenate([[0], np.cumsum(seg)])
    total = cum[-1]
    out = []
    for k in range(n):
        s = total * k / n
        i = int(np.searchsorted(cum, s, side="right") - 1)
        i = min(i, len(pts) - 1)
        u = (s - cum[i]) / max(seg[i], 1e-12)
        out.append(pts[i] * (1 - u) + nxt[i] * u)
    return np.array(out)


def loop_area(loop) -> float:
    x, y = loop[:, 0], loop[:, 1]
    return 0.5 * float(np.sum(x * np.roll(y, -1) - np.roll(x, -1) * y))


def loop_inward_normals(loop):
    """Per-vertex inward normals (mitred, clamped) of a closed 2D loop."""
    pts = np.asarray(loop, float)
    sign = 1.0 if loop_area(pts) > 0 else -1.0
    prev = np.roll(pts, 1, axis=0)
    nxt = np.roll(pts, -1, axis=0)
    e0 = _norm(pts - prev)
    e1 = _norm(nxt - pts)
    n0 = np.stack([-e0[:, 1], e0[:, 0]], axis=1) * sign
    n1 = np.stack([-e1[:, 1], e1[:, 0]], axis=1) * sign
    vn = _norm(n0 + n1)
    cosh = np.clip(np.einsum("ij,ij->i", vn, n0), 0.5, 1.0)
    return vn / cosh[:, None]


# --------------------------------------------------------------------------
# triangulation
# --------------------------------------------------------------------------


def _earclip(poly):
    poly = np.asarray(poly, float)
    if loop_area(poly) < 0:
        raise ValueError("earclip expects CCW polygon")
    idx = list(range(len(poly)))
    tris = []
    guard = 0
    while len(idx) > 3 and guard < 10000:
        guard += 1
        m = len(idx)
        best, best_q = None, -1.0
        ids = np.array(idx)
        P = poly[ids]
        for k in range(m):
            i0, i1, i2 = idx[k - 1], idx[k], idx[(k + 1) % m]
            a, b, c = poly[i0], poly[i1], poly[i2]
            cr = (b[0] - a[0]) * (c[1] - b[1]) - (b[1] - a[1]) * (c[0] - b[0])
            if cr <= 1e-10:
                continue
            # any other vertex strictly inside the candidate ear?
            d1 = (P[:, 0] - a[0]) * (b[1] - a[1]) - (P[:, 1] - a[1]) * (b[0] - a[0])
            d2 = (P[:, 0] - b[0]) * (c[1] - b[1]) - (P[:, 1] - b[1]) * (c[0] - b[0])
            d3 = (P[:, 0] - c[0]) * (a[1] - c[1]) - (P[:, 1] - c[1]) * (a[0] - c[0])
            inside = (d1 < -1e-9) & (d2 < -1e-9) & (d3 < -1e-9)
            same = (
                (np.abs(P - a).sum(1) < 1e-9)
                | (np.abs(P - b).sum(1) < 1e-9)
                | (np.abs(P - c).sum(1) < 1e-9)
            )
            if np.any(inside & ~same):
                continue
            la, lb, lc = np.linalg.norm(b - a), np.linalg.norm(c - b), np.linalg.norm(a - c)
            q = cr / (la * la + lb * lb + lc * lc)
            if q > best_q:
                best_q, best = q, k
        if best is None:
            best = 0
        k = best
        tris.append((idx[k - 1], idx[k], idx[(k + 1) % len(idx)]))
        idx.pop(k)
    if len(idx) == 3:
        tris.append(tuple(idx))
    return np.array(tris, np.int64)


def triangulate(outer, holes=()):
    """Triangulate a CCW polygon with optional holes. Returns (pts2d, tris)."""
    outer = np.asarray(outer, float)
    if loop_area(outer) < 0:
        outer = outer[::-1]
    poly = [tuple(p) for p in outer]
    for hole in holes:
        hole = np.asarray(hole, float)
        if loop_area(hole) > 0:
            hole = hole[::-1]  # holes must be CW
        cur = np.array(poly)
        # bridge the closest pair of vertices
        d = np.linalg.norm(cur[:, None, :] - hole[None, :, :], axis=2)
        oi, hi = np.unravel_index(np.argmin(d), d.shape)
        hole_seq = [tuple(hole[(hi + k) % len(hole)]) for k in range(len(hole) + 1)]
        poly = poly[: oi + 1] + hole_seq + poly[oi:]
    pts = np.array(poly)
    return pts, _earclip(pts)


# --------------------------------------------------------------------------
# solids
# --------------------------------------------------------------------------


def rounded_box(sx, sy, sz, r, m: int = 3):
    """Box with uniformly rounded edges / corners (clamp + push-out)."""
    half = np.array([sx, sy, sz], float) / 2
    r = min(r, half.min())
    inner = half - r

    def ticks(h, inn):
        t = [-inn, inn] if inn > 1e-9 else [0.0]
        ang = [math.radians(45.0 * k / m) for k in range(1, m + 1)]
        hi = [inn + r * math.tan(a) for a in ang]
        return np.array([-x for x in reversed(hi)] + t + hi)

    tx, ty, tz = ticks(half[0], inner[0]), ticks(half[1], inner[1]), ticks(half[2], inner[2])
    parts = []
    axes = [(0, 1, 2), (1, 2, 0), (2, 0, 1)]
    tk = [tx, ty, tz]
    for a, b, c in axes:
        for sgn in (-1.0, 1.0):
            ub, uc = tk[b], tk[c]
            v = np.zeros((len(ub) * len(uc), 3))
            v[:, a] = sgn * half[a]
            v[:, b] = np.repeat(ub, len(uc))
            v[:, c] = np.tile(uc, len(ub))
            clamped = np.clip(v, -inner, inner)
            d = v - clamped
            v = clamped + _norm(d) * r
            f = grid_faces(len(ub), len(uc), False, False)
            parts.append(outward_hint(v, f, axis=a, sgn=sgn))
    return outward(*merge(*parts))


def outward_hint(v, f, axis, sgn):
    """Orient an open patch so its normals point along sgn * axis."""
    a, b, c = v[f[:, 0]], v[f[:, 1]], v[f[:, 2]]
    n = np.cross(b - a, c - a).sum(axis=0)
    if n[axis] * sgn < 0:
        f = f[:, ::-1]
    return v, f


def lathe(profile, seg: int = 24, mod=None, closed_profile: bool = False):
    """Surface of revolution about +Y from an (r, y) profile.

    Rows at r == 0 collapse to poles (cleaned up by weld). `mod(theta, r, y, i)`
    may return a new (r, y) for lobes / pleats / dimples.
    """
    prof = np.asarray(profile, float)
    m = len(prof)
    v = np.zeros((seg * m, 3))
    for i in range(seg):
        th = TAU * i / seg
        c, s = math.cos(th), math.sin(th)
        for j in range(m):
            r, y = prof[j]
            if mod is not None:
                r, y = mod(th, r, y, j)
            v[i * m + j] = (r * c, y, r * s)
    f = grid_faces(seg, m, True, closed_profile)
    return outward(v, f)


def sweep_loop(
    loop,
    profile,
    closed_profile: bool = False,
    cap_start: str | None = None,
    cap_end: str | None = None,
    cap_rings: int = 3,
    centre=None,
    inset_sign: float = 1.0,
    do_outward: bool = True,
):
    """Sweep an (inset, y) profile around a closed 2D loop lying in XZ.

    Loop coordinates are (x, z). Positive inset moves toward the loop's
    interior. Caps ("rings" or None) close the first / last profile row with
    concentric rings toward `centre` (valid for outlines that are star-shaped
    about that point).
    """
    loop = np.asarray(loop, float)
    prof = np.asarray(profile, float)
    n, m = len(loop), len(prof)
    nrm = loop_inward_normals(loop) * inset_sign
    v = np.zeros((n * m, 3))
    for j in range(m):
        ring = loop + nrm * prof[j, 0]
        v[j::m, 0] = ring[:, 0]
        v[j::m, 1] = prof[j, 1]
        v[j::m, 2] = ring[:, 1]
    parts = [(v, grid_faces(n, m, True, closed_profile))]
    if centre is None:
        centre = loop.mean(axis=0)
    for which, mode in ((0, cap_start), (m - 1, cap_end)):
        if mode == "rings":
            ring = v[which::m]
            parts.append(cap_rings_fill(ring, (centre[0], prof[which, 1], centre[1]), cap_rings))
    out = merge(*parts)
    return outward(*out) if do_outward else out


def cap_rings_fill(ring, centre, k: int = 3, rim: float = 0.1):
    """Fill a (star-shaped) ring with k concentric rings + a centre vertex.

    A thin extra ring just inside the boundary (`rim` of the way to the
    centre) keeps the smoothed edge normals from bleeding across the whole
    flat cap, which otherwise shows as shading folds on fan triangles.
    """
    ring = np.asarray(ring, float)
    centre = np.asarray(centre, float)
    n = len(ring)
    rows = [ring]
    if rim > 0:
        rows.append(centre + (ring - centre) * (1.0 - rim))
    for i in range(1, k):
        s = 1.0 - i / k
        if rim > 0:
            s *= 1.0 - rim
        rows.append(centre + (ring - centre) * s)
    rows.append(np.repeat(centre[None, :], n, axis=0))
    v = np.concatenate(rows)
    faces = []
    for r in range(len(rows) - 1):
        for i in range(n):
            i1 = (i + 1) % n
            a, b, c, d = r * n + i, r * n + i1, (r + 1) * n + i1, (r + 1) * n + i
            faces.append((a, b, c))
            faces.append((a, c, d))
    return v, np.array(faces, np.int64)


def bevel_profile(height, r_bot, r_top, seg: int = 4):
    """(inset, y) profile of a wall with rounded bottom / top edges."""
    pts = []
    if r_bot > 0:
        for k in range(seg + 1):
            a = (math.pi / 2) * k / seg
            pts.append((r_bot * (1 - math.sin(a)), r_bot * (1 - math.cos(a))))
    else:
        pts.append((0.0, 0.0))
    if r_top > 0:
        for k in range(seg + 1):
            a = (math.pi / 2) * k / seg
            pts.append((r_top * (1 - math.cos(a)), height - r_top + r_top * math.sin(a)))
    else:
        pts.append((0.0, height))
    return np.array(pts)


def extrude(loop, height, r_bot=0.0, r_top=0.0, seg: int = 4, cap_rings: int = 3, centre=None):
    """Extrude a star-shaped XZ outline upward with rounded edges and caps."""
    prof = bevel_profile(height, r_bot, r_top, seg)
    return sweep_loop(
        loop, prof, cap_start="rings", cap_end="rings", cap_rings=cap_rings, centre=centre
    )


def extrude_holes(outer, holes, height, r_edge=0.0, seg: int = 3):
    """Extrude an outline with holes (ear-clipped caps, rounded edges)."""
    prof = bevel_profile(height, r_edge, r_edge, seg)
    parts = [sweep_loop(outer, prof, do_outward=False)]
    for hole in holes:
        parts.append(sweep_loop(hole, prof, inset_sign=-1.0, do_outward=False))
    # caps use the inset loops at the bottom / top
    o_n = loop_inward_normals(np.asarray(outer, float))
    inset = prof[0, 0]
    o_in = np.asarray(outer, float) + o_n * inset
    h_in = [np.asarray(h, float) - loop_inward_normals(np.asarray(h, float)) * inset for h in holes]
    pts, tris = triangulate(o_in, h_in)
    bottom = np.stack([pts[:, 0], np.zeros(len(pts)), pts[:, 1]], axis=1)
    top = np.stack([pts[:, 0], np.full(len(pts), height), pts[:, 1]], axis=1)
    # orient each piece explicitly: walls via neighbours is fragile, so use
    # per-piece hints and a final consistency pass in orient_consistent().
    parts.append((bottom, tris))
    parts.append((top, tris))
    v, f = merge(*parts)
    return orient_consistent(v, f)


def ring_between(outer, inner, profile):
    """Closed ring solid between two same-length loops.

    profile: (u, y) points, u in [0, 1] from the outer loop to the inner loop,
    forming a closed cross-section polygon.
    """
    outer = np.asarray(outer, float)
    inner = np.asarray(inner, float)
    prof = np.asarray(profile, float)
    n, m = len(outer), len(prof)
    v = np.zeros((n * m, 3))
    for j in range(m):
        p = outer + (inner - outer) * prof[j, 0]
        v[j::m, 0] = p[:, 0]
        v[j::m, 1] = prof[j, 1]
        v[j::m, 2] = p[:, 1]
    return outward(v, grid_faces(n, m, True, True))


def tube(path, radius, ring_seg: int = 8, closed: bool = False, cap_seg: int = 3):
    """Tube along a 3D path with rounded end caps (open) or seamless (closed)."""
    path = np.asarray(path, float)
    n = len(path)
    rad = np.full(n, radius, float) if np.isscalar(radius) else np.asarray(radius, float)
    if not closed and cap_seg > 0:
        t0 = _norm(path[1] - path[0])
        t1 = _norm(path[-1] - path[-2])
        head, hr, tail, tr = [], [], [], []
        for k in range(cap_seg, 0, -1):
            a = (math.pi / 2) * k / cap_seg
            head.append(path[0] - t0 * rad[0] * math.sin(a))
            hr.append(rad[0] * math.cos(a))
        for k in range(1, cap_seg + 1):
            a = (math.pi / 2) * k / cap_seg
            tail.append(path[-1] + t1 * rad[-1] * math.sin(a))
            tr.append(rad[-1] * math.cos(a))
        path = np.concatenate([np.array(head), path, np.array(tail)])
        rad = np.concatenate([np.array(hr), rad, np.array(tr)])
        n = len(path)
    if closed:
        tang = _norm(np.roll(path, -1, axis=0) - np.roll(path, 1, axis=0))
    else:
        tang = np.zeros_like(path)
        tang[1:-1] = path[2:] - path[:-2]
        tang[0] = path[1] - path[0]
        tang[-1] = path[-1] - path[-2]
        tang = _norm(tang)
    # parallel-transport frames
    ref = np.array([0.0, 1.0, 0.0])
    if abs(np.dot(ref, tang[0])) > 0.9:
        ref = np.array([1.0, 0.0, 0.0])
    nrm = np.zeros_like(path)
    nrm[0] = _norm(ref - tang[0] * np.dot(ref, tang[0]))
    for i in range(1, n):
        p = nrm[i - 1] - tang[i] * np.dot(nrm[i - 1], tang[i])
        nrm[i] = _norm(p)
    if closed:
        # distribute the closure twist along the loop
        p = nrm[-1] - tang[0] * np.dot(nrm[-1], tang[0])
        p = _norm(p)
        b0 = np.cross(tang[0], nrm[0])
        ang = math.atan2(float(np.dot(p, b0)), float(np.dot(p, nrm[0])))
        for i in range(n):
            a = -ang * i / n
            b = np.cross(tang[i], nrm[i])
            nrm[i] = nrm[i] * math.cos(a) + b * math.sin(a)
    v = np.zeros((n * ring_seg, 3))
    for i in range(n):
        b = np.cross(tang[i], nrm[i])
        for j in range(ring_seg):
            a = TAU * j / ring_seg
            v[i * ring_seg + j] = path[i] + (nrm[i] * math.cos(a) + b * math.sin(a)) * rad[i]
    return outward(v, grid_faces(n, ring_seg, closed, True))


def cubesphere(n: int = 10):
    """Unit-sphere directions on a cube-sphere grid: (dirs, faces)."""
    t = np.linspace(-1, 1, n + 1)
    # tangent-warp for more even spacing
    t = np.tan(t * math.pi / 4)
    parts = []
    for a, b, c in ((0, 1, 2), (1, 2, 0), (2, 0, 1)):
        for sgn in (-1.0, 1.0):
            v = np.zeros(((n + 1) * (n + 1), 3))
            v[:, a] = sgn
            v[:, b] = np.repeat(t, n + 1)
            v[:, c] = np.tile(t, n + 1)
            f = grid_faces(n + 1, n + 1, False, False)
            parts.append(outward_hint(v, f, axis=a, sgn=sgn))
    v, f = merge(*parts)
    v = _norm(v)
    v, f = weld(v, f)
    return v, f


def sphere_fn(fn, n: int = 10):
    """Deformed sphere: fn(dirs (N,3)) -> positions (N,3)."""
    d, f = cubesphere(n)
    return outward(fn(d), f)


def smax(a, b, w):
    """Polynomial smooth max with blend width w."""
    h = np.maximum(w - np.abs(a - b), 0.0) / w
    return np.maximum(a, b) + h * h * w * 0.25


def smin(a, b, w):
    return -smax(-a, -b, w)


def orient_consistent(v, f):
    """Per connected shell: make winding consistent, then face outward.

    Robust against generators that emit caps / patches with mixed winding.
    Returns welded (v, f).
    """
    v, f = weld(v, f)
    f = f.copy()
    edge_map: dict[tuple[int, int], list[int]] = {}
    for fi, tri in enumerate(f):
        for k in range(3):
            a, b = int(tri[k]), int(tri[(k + 1) % 3])
            edge_map.setdefault((min(a, b), max(a, b)), []).append(fi)
    seen = np.zeros(len(f), bool)
    for start in range(len(f)):
        if seen[start]:
            continue
        seen[start] = True
        stack = [start]
        comp = [start]
        while stack:
            fi = stack.pop()
            tri = f[fi]
            for k in range(3):
                a, b = int(tri[k]), int(tri[(k + 1) % 3])
                for gi in edge_map[(min(a, b), max(a, b))]:
                    if gi == fi or seen[gi]:
                        continue
                    g = f[gi]
                    # a consistent neighbour walks the shared edge the other way
                    for q in range(3):
                        if int(g[q]) == a and int(g[(q + 1) % 3]) == b:
                            f[gi] = g[::-1]
                            break
                    seen[gi] = True
                    stack.append(gi)
                    comp.append(gi)
        idx = np.array(comp)
        cf = f[idx]
        centre = v[np.unique(cf)].mean(axis=0)
        if signed_volume(v - centre, cf) < 0:
            f[idx] = cf[:, ::-1]
    return v, f


# --------------------------------------------------------------------------
# finishing
# --------------------------------------------------------------------------


def fit(v, size):
    """Centre the bbox at the origin and scale it to exactly `size`."""
    v = np.asarray(v, float)
    lo, hi = v.min(axis=0), v.max(axis=0)
    ext = np.maximum(hi - lo, 1e-9)
    return (v - (lo + hi) / 2) * (np.asarray(size, float) / ext)


def smooth_normals(v, f, crease_deg: float = 40.0):
    """Angle-weighted normals with crease splitting. Returns (v, n, f)."""
    a, b, c = v[f[:, 0]], v[f[:, 1]], v[f[:, 2]]
    fn = _norm(np.cross(b - a, c - a))
    # corner angles
    ang = np.zeros((len(f), 3))
    for k in range(3):
        p, q, r = v[f[:, k]], v[f[:, (k + 1) % 3]], v[f[:, (k + 2) % 3]]
        d1, d2 = _norm(q - p), _norm(r - p)
        ang[:, k] = np.arccos(np.clip(np.einsum("ij,ij->i", d1, d2), -1, 1))
    incident: list[list[tuple[int, int]]] = [[] for _ in range(len(v))]
    for fi in range(len(f)):
        for k in range(3):
            incident[int(f[fi, k])].append((fi, k))
    cos_c = math.cos(math.radians(crease_deg))
    out_v, out_n = [], []
    lookup: dict[tuple, int] = {}
    new_f = np.zeros_like(f)
    for fi in range(len(f)):
        for k in range(3):
            vi = int(f[fi, k])
            acc = np.zeros(3)
            for gi, gk in incident[vi]:
                if float(np.dot(fn[fi], fn[gi])) >= cos_c:
                    acc += fn[gi] * ang[gi, gk]
            nn = acc / max(np.linalg.norm(acc), 1e-12)
            key = (vi, int(round(nn[0] * 500)), int(round(nn[1] * 500)), int(round(nn[2] * 500)))
            idx = lookup.get(key)
            if idx is None:
                idx = len(out_v)
                lookup[key] = idx
                out_v.append(v[vi])
                out_n.append(nn)
            new_f[fi, k] = idx
    return np.array(out_v), np.array(out_n), new_f


def finish(part, size, crease_deg: float = 40.0):
    """weld -> fit to design size -> crease-aware normals."""
    v, f = part
    v, f = orient_consistent(v, f)
    v = fit(v, size)
    v, f = weld(v, f, tol=1e-6)
    v, n, f = smooth_normals(v, f, crease_deg)
    return v.astype(np.float32), n.astype(np.float32), f.astype(np.uint32)


def edge_report(v, f):
    """(boundary_edges, non_manifold_edges) after welding positions."""
    v2, f2 = weld(v, f, tol=1e-5)
    count: dict[tuple[int, int], int] = {}
    for tri in f2:
        for k in range(3):
            a, b = int(tri[k]), int(tri[(k + 1) % 3])
            key = (min(a, b), max(a, b))
            count[key] = count.get(key, 0) + 1
    boundary = sum(1 for c in count.values() if c == 1)
    nonman = sum(1 for c in count.values() if c > 2)
    return boundary, nonman
