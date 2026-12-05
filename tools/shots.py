#!/usr/bin/env python3
"""Mock screenshots without opening Studio.

    python3 tools/shots.py [--reuse] [--only lobby,playing]

Runs tests/engine/client.luau in a Luau Execution session (the real server and client
code, playing a round against stand-ins), then draws what it returned: each kitchen
from the client's own camera (tools/preview/render_scene.mjs) with the HUD and menus
laid over it (tools/preview/gui/render_gui.mjs). Output: out/shots/<name>.png.

These are previews, not captures: geometry, layout and colours are faithful, lighting
and particles are not. --reuse skips the engine run and redraws the last result.
"""
from __future__ import annotations

import argparse
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "out" / "shots"
RESULT = OUT / "client.json"
WIDTH, HEIGHT, FOV = 1280, 720, 32


def run(cmd: list[str]) -> None:
    proc = subprocess.run(cmd, capture_output=True, text=True)
    if proc.returncode != 0:
        sys.stderr.write(proc.stdout + proc.stderr)
        raise SystemExit(f"failed: {' '.join(cmd[:3])} ...")
    for line in (proc.stdout + proc.stderr).splitlines():
        if "warning" in line.lower() or "wrote" in line.lower():
            print("   ", line.strip())


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--reuse", action="store_true")
    parser.add_argument("--only")
    parser.add_argument("--viewport", default="1280x720", help="screen to emulate, e.g. 844x390")
    parser.add_argument("--device", default="keyboard", choices=["keyboard", "gamepad", "touch"])
    parser.add_argument("--tag", help="write into out/shots/<tag>/ instead of out/shots/")
    ns = parser.parse_args()
    global OUT, RESULT, WIDTH, HEIGHT
    WIDTH, HEIGHT = (int(v) for v in ns.viewport.lower().split("x"))
    if ns.tag:
        OUT = OUT / ns.tag
        RESULT = OUT / "client.json"
    OUT.mkdir(parents=True, exist_ok=True)

    if not ns.reuse:
        source = (ROOT / "tests" / "engine" / "client.luau").read_text()
        marker = 'local VIEW_W, VIEW_H, DEVICE = 1280, 720, "keyboard"'
        if marker not in source:
            raise SystemExit("tests/engine/client.luau lost its VIEW_W / VIEW_H / DEVICE line")
        script = OUT / "client.run.luau"
        script.write_text(source.replace(marker, f'local VIEW_W, VIEW_H, DEVICE = {WIDTH}, {HEIGHT}, "{ns.device}"'))
        subprocess.run(
            [sys.executable, str(ROOT / "tools" / "oc.py"), "run", str(script),
             "--timeout", "240", "--out", str(RESULT)],
            check=True,
        )
    data = json.loads(RESULT.read_text())
    if data.get("failures") or data.get("problems"):
        print("engine run reported:", json.dumps({k: data.get(k) for k in ("failures", "problems")}, indent=1))

    uploaded = json.loads((ROOT / "assets" / "uploaded.json").read_text())
    images = {
        f"rbxassetid://{entry['assetId']}": str(ROOT / entry["file"])
        for entry in uploaded.values()
        if entry["type"] == "Image"
    }
    image_map = OUT / "images.json"
    image_map.write_text(json.dumps(images))

    wanted = set(ns.only.split(",")) if ns.only else None
    for name, scene in data["scenes"].items():
        if wanted and name not in wanted:
            continue
        print(name)
        scene_json = OUT / f"{name}.scene.json"
        scene_png = OUT / f"{name}.scene.png"
        scene_json.write_text(scene)
        cam = data["cameras"][name]
        run([
            "node", str(ROOT / "tools" / "preview" / "render_scene.mjs"), str(scene_json), str(scene_png),
            "--width", str(WIDTH), "--height", str(HEIGHT), "--fov", str(FOV),
            "--cam", ",".join(f"{v:.3f}" for v in cam[:3]),
            "--target", ",".join(f"{v:.3f}" for v in cam[3:]),
        ])
        dump_json = OUT / f"{name}.gui.json"
        dump_json.write_text(json.dumps(data["dumps"][name]))
        run([
            "node", str(ROOT / "tools" / "preview" / "gui" / "render_gui.mjs"), str(dump_json), str(OUT / f"{name}.png"),
            "--width", str(WIDTH), "--height", str(HEIGHT), "--scale", "1",
            "--bg-image", str(scene_png), "--images", str(image_map),
        ])
        boards = data["dumps"].get(name + "_billboards") or []
        (OUT / f"{name}.billboards.json").write_text(json.dumps(boards))


if __name__ == "__main__":
    main()
