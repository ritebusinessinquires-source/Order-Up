#!/usr/bin/env python3
"""Builds assets/images/previews.png, the kitchen pictures shown in the picker.

Takes the `preview_<kitchen>` scenes recorded by the client engine test (run
tools/shots.py first), renders each from the camera the test framed it with, and
packs them into one sheet laid out by assets/images/previews.json. Upload the sheet
with tools/oc.py and re-run tools/gen_assets.py when the kitchens change.

These are renders of the game's own geometry made outside Roblox, so colours and
lighting are close to, not identical with, what the engine draws.
"""
from __future__ import annotations

import json
import subprocess
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "out" / "previews"
RESULT = ROOT / "out" / "shots" / "client.json"
SUPERSAMPLE = 2
FOV = 32


def main() -> None:
    layout = json.loads((ROOT / "assets" / "images" / "previews.json").read_text())
    cell_w, cell_h = layout["cell"]
    data = json.loads(RESULT.read_text())
    OUT.mkdir(parents=True, exist_ok=True)
    sheet = Image.new("RGB", tuple(layout["size"]), (255, 247, 232))
    for name, (column, row) in layout["cells"].items():
        key = f"preview_{name}"
        if key not in data["scenes"]:
            raise SystemExit(f"{RESULT} has no scene {key}; run tools/shots.py first")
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
