#!/usr/bin/env python3
"""Builds assets/images/previews.png, the kitchen pictures shown in the picker.

Runs tests/engine/previews.luau in a Luau Execution session (the place must hold the
current build: tools/oc.py save), which builds the plaza and every kitchen and returns
them as scenes with the camera the client would frame them with. Each is rendered and
packed into one sheet laid out by assets/images/previews.json. Upload the sheet with
tools/oc.py and re-run tools/gen_assets.py when the kitchens change. --reuse redraws
the last engine result.

These are renders of the game's own geometry made outside Roblox, so colours and
lighting are close to, not identical with, what the engine draws.
"""
from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "out" / "previews"
RESULT = OUT / "scenes.json"
SUPERSAMPLE = 2
FOV = 32
PARTS = 4


def main() -> None:
    layout = json.loads((ROOT / "assets" / "images" / "previews.json").read_text())
    cell_w, cell_h = layout["cell"]
    OUT.mkdir(parents=True, exist_ok=True)
    if "--reuse" not in sys.argv:
        source = (ROOT / "tests" / "engine" / "previews.luau").read_text()
        marker = "local PART, PARTS = 1, 1"
        if marker not in source:
            raise SystemExit("previews.luau has lost its PART line")
        merged = {"scenes": {}, "cameras": {}}
        for part in range(1, PARTS + 1):  # one session may only return so much
            script = OUT / f"part{part}.luau"
            script.write_text(source.replace(marker, f"local PART, PARTS = {part}, {PARTS}"))
            result = OUT / f"part{part}.json"
            subprocess.run(
                [sys.executable, str(ROOT / "tools" / "oc.py"), "run", str(script),
                 "--timeout", "240", "--out", str(result)],
                check=True,
            )
            data = json.loads(result.read_text())
            while isinstance(data, (str, list)):  # the engine wraps what a script returns
                data = json.loads(data) if isinstance(data, str) else data[0]
            merged["scenes"].update(data["scenes"])
            merged["cameras"].update(data["cameras"])
        RESULT.write_text(json.dumps(merged))
    data = json.loads(RESULT.read_text())
    sheet = Image.new("RGB", tuple(layout["size"]), (255, 247, 232))
    for name, (column, row) in layout["cells"].items():
        key = name
        if key not in data["scenes"]:
            raise SystemExit(f"{RESULT} has no scene {key}")
        scene_json = OUT / f"{name}.scene.json"
        scene_png = OUT / f"{name}.png"
        scene = json.loads(data["scenes"][key])
        scene.pop("title", None)  # the renderer would stamp the scene's name on the picture
        scene.pop("labels", None)
        scene_json.write_text(json.dumps(scene))
        cam = data["cameras"][key]
        subprocess.run(
            [
                "node", str(ROOT / "tools" / "preview" / "render_scene.mjs"), str(scene_json), str(scene_png),
                "--width", str(cell_w * SUPERSAMPLE), "--height", str(cell_h * SUPERSAMPLE), "--fov", str(FOV),
                "--cam", ",".join(f"{v:.3f}" for v in cam[:3]),
                "--target", ",".join(f"{v:.3f}" for v in cam[3:]),
            ],
            check=True,
            stdout=subprocess.DEVNULL,
        )
        picture = Image.open(scene_png).convert("RGB").resize((cell_w, cell_h), Image.LANCZOS)
        sheet.paste(picture, (column * cell_w, row * cell_h))
        print(name)
    target = ROOT / "assets" / "images" / "previews.png"
    sheet.save(target, optimize=True)
    print("wrote", target.relative_to(ROOT), sheet.size)


if __name__ == "__main__":
    main()
