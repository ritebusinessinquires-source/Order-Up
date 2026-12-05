#!/usr/bin/env python3
"""Turn the uploaded mesh-kit Model into assets/roblox/MeshKit.rbxm.

    python3 tools/meshkit/build.py
    python3 tools/oc.py upload --type Model --key meshkit --name "OrderUp Mesh Kit" \
        --file assets/meshes/kit_roblox.glb
    python3 tools/fetch_meshkit.py

Roblox converts the uploaded .glb into MeshParts. This script loads that Model in a Luau
Execution session, flattens it into a folder of templates and saves the serialised
folder so Rojo can put it in ReplicatedStorage.Assets.MeshKit. Every mesh is checked
against assets/meshes/kit.glb (bounding size plus a raycast fingerprint), so an import
that turned or mirrored a mesh is caught here instead of in the game.
"""
from __future__ import annotations

import base64
import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools" / "meshkit"))
import fingerprint  # noqa: E402

# A lopsided axis has to keep its sign and stay within TOLERANCE of the source mesh.
# The engine casts against collision hulls, which only approximate the render mesh.
LOPSIDED = 0.04
TOLERANCE = 0.06
OUT = ROOT / "assets" / "roblox" / "MeshKit.rbxm"


def main() -> None:
    uploaded = json.loads((ROOT / "assets" / "uploaded.json").read_text())
    asset_id = uploaded["meshkit"]["assetId"]
    manifest = json.loads((ROOT / "assets" / "meshes" / "manifest.json").read_text())
    source = (ROOT / "tools" / "engine" / "export_meshkit.luau").read_text()
    source = source.replace("local ASSET_ID = 0", f"local ASSET_ID = {asset_id}")

    with tempfile.TemporaryDirectory() as tmp:
        script = Path(tmp) / "export.luau"
        result = Path(tmp) / "result.json"
        script.write_text(source)
        subprocess.run(
            [sys.executable, str(ROOT / "tools" / "oc.py"), "run", str(script),
             "--timeout", "180", "--out", str(result)],
            check=True,
        )
        data = json.loads(result.read_text())

    problems = []
    facts = data["facts"]
    reference = fingerprint.fingerprints(str(ROOT / "assets" / "meshes" / "kit.glb"))
    checked = 0
    for name, want in manifest.items():
        got = facts.get(name)
        if not got:
            problems.append(f"{name}: missing from the imported model")
            continue
        if any(abs(got["size"][i] - want["size"][i]) > 0.02 for i in range(3)):
            problems.append(f"{name}: size {got['size']} != {want['size']}")
            continue
        for axis, ref in reference[name].items():
            seen = got["casts"][axis]
            for i, label in enumerate("XYZ"):
                if label == axis or abs(ref[i]) < LOPSIDED:
                    continue
                checked += 1
                if seen[i] * ref[i] <= 0 or abs(seen[i] - ref[i]) > TOLERANCE:
                    problems.append(
                        f"{name}: cast along {axis}, {label} offset {seen[i]:+.3f} "
                        f"but the source mesh has {ref[i]:+.3f}"
                    )
    for name in facts:
        if name not in manifest:
            problems.append(f"{name}: not in the manifest")

    print(f"{len(facts)} meshes imported, {checked} lopsided-axis checks")
    if problems:
        print("\n".join(problems))
        raise SystemExit("mesh kit does not match assets/meshes/kit.glb")

    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_bytes(base64.b64decode(data["rbxm"]))
    print(f"wrote {OUT.relative_to(ROOT)} ({OUT.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
