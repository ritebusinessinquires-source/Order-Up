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
import math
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


def draw_billboards(scene_png: Path, out_png: Path, boards: list, cam: list, image_map: Path, name: str) -> None:
    """Paints each world-space BillboardGui onto the scene where the camera would see it.

    Every board is laid out by the GUI renderer at the size it has on screen (its Size in
    studs at its distance), over the patch of scene behind it, and pasted back.
    """
    from PIL import Image

    image = Image.open(scene_png).convert("RGB")
    eye, target = cam[:3], cam[3:]
    forward = [t - e for e, t in zip(eye, target)]
    norm = math.sqrt(sum(v * v for v in forward))
    forward = [v / norm for v in forward]
    right = [-forward[2], 0.0, forward[0]]  # forward x up(0,1,0), normalised below
    rn = math.sqrt(sum(v * v for v in right)) or 1.0
    right = [v / rn for v in right]
    up = [
        right[1] * forward[2] - right[2] * forward[1],
        right[2] * forward[0] - right[0] * forward[2],
        right[0] * forward[1] - right[1] * forward[0],
    ]
    tan_v = math.tan(math.radians(FOV) / 2)

    placed = []
    for board in boards:
        size = (board.get("dump", {}).get("props") or {}).get("Size")
        if not size:
            continue
        rel = [p - e for p, e in zip(board["pos"], eye)]
        depth = sum(a * b for a, b in zip(rel, forward))
        if depth <= 1:
            continue
        per_stud = HEIGHT / (2 * depth * tan_v)
        width = size[0] * per_stud + size[1]
        height = size[2] * per_stud + size[3]
        centre_x = WIDTH / 2 + sum(a * b for a, b in zip(rel, right)) * per_stud
        centre_y = HEIGHT / 2 - sum(a * b for a, b in zip(rel, up)) * per_stud
        placed.append((depth, board, width, height, centre_x, centre_y))

    for index, (_, board, width, height, centre_x, centre_y) in enumerate(sorted(placed, key=lambda e: -e[0])):
        w, h = max(2, round(width)), max(2, round(height))
        left, top = round(centre_x - w / 2), round(centre_y - h / 2)
        if left >= WIDTH or top >= HEIGHT or left + w <= 0 or top + h <= 0:
            continue
        patch = OUT / f"{name}.bb{index}.bg.png"
        result = OUT / f"{name}.bb{index}.png"
        dump = OUT / f"{name}.bb{index}.json"
        image.crop((left, top, left + w, top + h)).save(patch)
        dump.write_text(json.dumps(board["dump"]))
        run([
            "node", str(ROOT / "tools" / "preview" / "gui" / "render_gui.mjs"), str(dump), str(result),
            "--width", str(w), "--height", str(h), "--scale", "1", "--layout", "js",
            "--bg-image", str(patch), "--images", str(image_map),
        ])
        image.paste(Image.open(result).convert("RGB"), (left, top))
        for scrap in (patch, result, dump):
            scrap.unlink(missing_ok=True)
    image.save(out_png)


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
        pass_marker = "local SHOT_PASS = 0"
        if pass_marker not in source:
            raise SystemExit("tests/engine/client.luau lost its SHOT_PASS line")
        source = source.replace(marker, f'local VIEW_W, VIEW_H, DEVICE = {WIDTH}, {HEIGHT}, "{ns.device}"')
        merged: dict = {}
        for number in (1, 2, 3):  # three passes: one result may not exceed 4 MB
            script = OUT / "client.run.luau"
            part = OUT / f"client.{number}.json"
            script.write_text(source.replace(pass_marker, f"local SHOT_PASS = {number}"))
            subprocess.run(
                [sys.executable, str(ROOT / "tools" / "oc.py"), "run", str(script),
                 "--timeout", "240", "--out", str(part)],
                check=True,
            )
            piece = json.loads(part.read_text())
            while isinstance(piece, (str, list)):  # the engine wraps what a script returns
                piece = json.loads(piece) if isinstance(piece, str) else piece[0]
            part.unlink()
            for key, value in piece.items():
                if value == [] and isinstance(merged.get(key), dict):
                    continue  # an empty Lua table comes back as a list
                if isinstance(value, dict):
                    merged.setdefault(key, {}).update(value)
                elif key in ("failures", "problems", "steps"):
                    merged[key] = list(dict.fromkeys([*merged.get(key, []), *value]))
                else:
                    merged[key] = value
        RESULT.write_text(json.dumps(merged))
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

    # snapshots that share another one's world (see `sceneOf` in tests/engine/client.luau)
    for name, source in (data.get("aliases") or {}).items():
        data["scenes"][name] = data["scenes"][source]
        data["cameras"][name] = data["cameras"][source]
        data["dumps"].setdefault(name + "_billboards", data["dumps"].get(source + "_billboards"))

    wanted = set(ns.only.split(",")) if ns.only else None
    for name, scene in data["scenes"].items():
        if name.startswith("preview_") or (wanted and name not in wanted):
            continue  # preview_* scenes are the kitchen pictures: see tools/previews.py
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
        boards = data["dumps"].get(name + "_billboards") or []
        (OUT / f"{name}.billboards.json").write_text(json.dumps(boards))
        world_png = OUT / f"{name}.world.png"
        draw_billboards(scene_png, world_png, boards, cam, image_map, name)
        dump_json = OUT / f"{name}.gui.json"
        dump_json.write_text(json.dumps(data["dumps"][name]))
        run([
            "node", str(ROOT / "tools" / "preview" / "gui" / "render_gui.mjs"), str(dump_json), str(OUT / f"{name}.png"),
            "--width", str(WIDTH), "--height", str(HEIGHT), "--scale", "1",
            "--bg-image", str(world_png), "--images", str(image_map),
        ])


if __name__ == "__main__":
    main()
