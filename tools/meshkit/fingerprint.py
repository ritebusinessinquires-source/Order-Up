"""Orientation fingerprint shared by the mesh-kit import check.

For each mesh, rays are cast inward along X, Y and Z on a regular grid over the bounding
box and the mean first-hit point is recorded. tools/engine/export_meshkit.luau measures
the same thing on the imported MeshParts, so a mesh that arrives turned or mirrored
shows up as a sign change on its lopsided axes.
"""
from __future__ import annotations

import json
import struct

import numpy as np

GRID = 16
AXES = {"X": 0, "Y": 1, "Z": 2}


def load_glb(path: str) -> dict[str, tuple[np.ndarray, np.ndarray]]:
    data = open(path, "rb").read()
    _, _, length = struct.unpack("<III", data[:12])
    offset, chunks = 12, []
    while offset < length:
        size, _ = struct.unpack("<II", data[offset : offset + 8])
        chunks.append(data[offset + 8 : offset + 8 + size])
        offset += 8 + size
    gltf, blob = json.loads(chunks[0]), chunks[1]

    def accessor(index: int) -> np.ndarray:
        acc = gltf["accessors"][index]
        view = gltf["bufferViews"][acc["bufferView"]]
        start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
        width = {"SCALAR": 1, "VEC2": 2, "VEC3": 3}[acc["type"]]
        dtype = {5126: "<f4", 5125: "<u4", 5123: "<u2"}[acc["componentType"]]
        return np.frombuffer(blob, dtype=dtype, count=acc["count"] * width, offset=start).reshape(-1, width)

    out = {}
    for mesh in gltf["meshes"]:
        prim = mesh["primitives"][0]
        out[mesh["name"]] = (
            accessor(prim["attributes"]["POSITION"]).astype(float),
            accessor(prim["indices"]).reshape(-1, 3),
        )
    return out


def cast(vertices: np.ndarray, faces: np.ndarray, axis: str, grid: int = GRID) -> tuple[int, list[float]]:
    """Mean first-hit point (relative to the bbox centre) of rays fired along -axis."""
    lo, hi = vertices.min(0), vertices.max(0)
    size = hi - lo
    ax = AXES[axis]
    a, b = [i for i in range(3) if i != ax]
    tri = vertices[faces] - (lo + hi) / 2
    A, B, C = tri[:, 0], tri[:, 1], tri[:, 2]
    den = (B[:, b] - C[:, b]) * (A[:, a] - C[:, a]) + (C[:, a] - B[:, a]) * (A[:, b] - C[:, b])
    ok = np.abs(den) > 1e-12
    den = np.where(ok, den, 1)
    hits, total = 0, np.zeros(3)
    for i in range(grid):
        for j in range(grid):
            pa = ((i + 0.5) / grid - 0.5) * size[a]
            pb = ((j + 0.5) / grid - 0.5) * size[b]
            l1 = ((B[:, b] - C[:, b]) * (pa - C[:, a]) + (C[:, a] - B[:, a]) * (pb - C[:, b])) / den
            l2 = ((C[:, b] - A[:, b]) * (pa - C[:, a]) + (A[:, a] - C[:, a]) * (pb - C[:, b])) / den
            l3 = 1 - l1 - l2
            inside = ok & (l1 >= 0) & (l2 >= 0) & (l3 >= 0)
            if inside.any():
                depth = (l1 * A[:, ax] + l2 * B[:, ax] + l3 * C[:, ax])[inside].max()
                point = np.zeros(3)
                point[ax], point[a], point[b] = depth, pa, pb
                hits += 1
                total += point
    return hits, (total / max(hits, 1)).tolist()


def fingerprints(path: str) -> dict[str, dict[str, list[float]]]:
    return {
        name: {axis: cast(v, f, axis)[1] for axis in AXES}
        for name, (v, f) in load_glb(path).items()
    }
