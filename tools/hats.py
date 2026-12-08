#!/usr/bin/env python3
"""Pictures of every hat on a plain R6 chef: out/hats/<id>_front.png, _side.png, _top.png
and out/hats/sheet.png. --kitchen draws them as worn in a kitchen, each in its chef's
colour. Runs tests/engine/hats.luau in the place (tools/oc.py save
first). --reuse redraws the last engine result.

Rendered outside Roblox: shapes, sizes and where a hat sits are exact; lighting is not,
and particles, lights and trails are not drawn at all.
"""
from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "out" / "hats"
VIEWS = {"front": (0, 0.6, 7.5), "side": (7.5, 0.6, 0.01), "top": (0.01, 9, 5.5)}
HEAD_Y = 4.5  # an R6 head's centre above the floor


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    result = OUT / "result.json"
    if "--reuse" not in sys.argv:
        source = (ROOT / "tests" / "engine" / "hats.luau").read_text()
        marker = "local TINT = false"
        if marker not in source:
            raise SystemExit("hats.luau has lost its TINT line")
        script = OUT / "run.luau"
        script.write_text(source.replace(marker, "local TINT = true") if "--kitchen" in sys.argv else source)
        subprocess.run(
            [sys.executable, str(ROOT / "tools" / "oc.py"), "run", str(script),
             "--timeout", "120", "--out", str(result)],
            check=True,
        )
    data = json.loads(result.read_text())
    while isinstance(data, (str, list)):
        data = json.loads(data) if isinstance(data, str) else data[0]
    print("failures:", data["failures"])
    for hat, fit in data["fit"].items():
        print(f"{hat:10} sits {fit['sits']:+.2f}  tall {fit['tall']:.2f}  wide {fit['wide']:.2f}")
    scene = json.loads(data["scene"])
    scene.pop("title", None)
    hats = data["hats"]
    size = 420
    sheet = Image.new("RGB", (size * len(hats), size * len(VIEWS) + 30), (226, 232, 240))
    draw = ImageDraw.Draw(sheet)
    for column, hat in enumerate(hats):
        x = (column - (len(hats) - 1) / 2) * data["spacing"]
        target = (x, HEAD_Y + 0.9, 0)
        # this chef only: the neighbours would stand in the way of a side view
        mine = dict(scene, parts=[p for p in scene["parts"] if abs(p["cf"][0] - x) < data["spacing"] / 2])
        scene_json = OUT / f"{hat}.scene.json"
        scene_json.write_text(json.dumps(mine))
        for row, (view, offset) in enumerate(VIEWS.items()):
            png = OUT / f"{hat}_{view}.png"
            cam = (target[0] + offset[0], target[1] + offset[1], target[2] + offset[2])
            subprocess.run(
                ["node", str(ROOT / "tools" / "preview" / "render_scene.mjs"), str(scene_json), str(png),
                 "--width", str(size), "--height", str(size), "--fov", "30",
                 "--cam", ",".join(f"{v:.3f}" for v in cam), "--target", ",".join(f"{v:.3f}" for v in target)],
                check=True, stdout=subprocess.DEVNULL,
            )
            sheet.paste(Image.open(png).convert("RGB"), (column * size, row * size + 30))
        draw.text((column * size + 10, 8), hat, fill=(30, 30, 40))
    sheet.save(OUT / "sheet.png")
    print("wrote", (OUT / "sheet.png").relative_to(ROOT))


if __name__ == "__main__":
    main()
