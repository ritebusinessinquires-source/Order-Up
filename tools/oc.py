#!/usr/bin/env python3
"""Open Cloud helper for Order Up!

  tools/oc.py build                       rojo build -> build/OrderUp.rbxl
  tools/oc.py save [--publish]            build + upload the place (new version)
  tools/oc.py run <script.luau> [--version N] [--timeout 120] [--raw]
                                          run a script in the place via Luau Execution
  tools/oc.py upload --type Model|Image|Decal|Audio|Animation --name NAME --file PATH [--desc TEXT]
                                          upload an asset to the group; records it in assets/uploaded.json

Credentials: set ROBLOX_API_KEY, or run behind a proxy that injects them (as in CI
sandboxes). Requests go through curl so proxy/CA environment settings are honoured.
"""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# Two experiences: "test" (where changes go first) and "live" (the public game). The test
# one is the default, so nothing reaches players by accident: pass --target live, or set
# ORDERUP_TARGET=live, to save, publish or run against the public game.
TARGETS = {
    "test": ("10782085193", "73301269232415"),
    "live": ("10781547546", "133822529285162"),
}
TARGET = os.environ.get("ORDERUP_TARGET", "test")
for _i, _arg in enumerate(sys.argv):
    if _arg == "--target" and _i + 1 < len(sys.argv):
        TARGET = sys.argv[_i + 1]
        del sys.argv[_i : _i + 2]
        break
if TARGET not in TARGETS:
    raise SystemExit(f"unknown target {TARGET!r}: use test or live")
UNIVERSE_ID = os.environ.get("ORDERUP_UNIVERSE_ID", TARGETS[TARGET][0])
PLACE_ID = os.environ.get("ORDERUP_PLACE_ID", TARGETS[TARGET][1])
GROUP_ID = os.environ.get("ORDERUP_GROUP_ID", "1104976471")
API = "https://apis.roblox.com"
# the last saved version of each place (test and live are different places)
LAST_VERSION = ROOT / "build" / ("last_version.txt" if TARGET == "test" else f"last_version_{TARGET}.txt")
BUILD = ROOT / "build" / "OrderUp.rbxl"
UPLOADED = ROOT / "assets" / "uploaded.json"

MIME = {
    ".glb": "model/gltf-binary",
    ".gltf": "model/gltf+json",
    ".fbx": "model/fbx",
    ".rbxm": "model/x-rbxm",
    ".png": "image/png",
    ".jpg": "image/jpeg",
    ".jpeg": "image/jpeg",
    ".ogg": "audio/ogg",
    ".wav": "audio/wav",
    ".mp3": "audio/mpeg",
    ".flac": "audio/flac",
}


def curl(args: list[str], timeout: int = 180) -> tuple[int, str]:
    cmd = ["curl", "-sS", "-m", str(timeout), "-w", "\n%{http_code}"]
    key = os.environ.get("ROBLOX_API_KEY")
    if key:
        cmd += ["-H", f"x-api-key: {key}"]
    proc = subprocess.run(cmd + args, capture_output=True, text=True)
    if proc.returncode != 0:
        raise SystemExit(f"curl failed ({proc.returncode}): {proc.stderr.strip()}")
    body, _, code = proc.stdout.rpartition("\n")
    return int(code), body


def api_json(method: str, path: str, payload: dict | None = None, timeout: int = 180) -> dict:
    args = ["-X", method, f"{API}{path}"]
    if payload is not None:
        args += ["-H", "Content-Type: application/json", "--data-binary", json.dumps(payload)]
    for attempt in range(6):
        code, body = curl(args, timeout)
        if code == 429 or code >= 500:
            time.sleep(2 ** attempt)
            continue
        if code >= 400:
            raise SystemExit(f"{method} {path} -> HTTP {code}\n{body}")
        return json.loads(body) if body.strip() else {}
    raise SystemExit(f"{method} {path} kept failing (last HTTP {code})\n{body}")


def poll_operation(path: str, what: str, tries: int = 90) -> dict:
    for _ in range(tries):
        op = api_json("GET", f"/assets/v1/{path}")
        if op.get("done"):
            if "error" in op:
                raise SystemExit(f"{what} failed: {json.dumps(op['error'])}")
            return op.get("response", {})
        time.sleep(2)
    raise SystemExit(f"{what}: operation {path} did not finish")


def cmd_build(_: argparse.Namespace) -> None:
    BUILD.parent.mkdir(exist_ok=True)
    subprocess.run(
        ["rojo", "build", str(ROOT / "default.project.json"), "-o", str(BUILD)], check=True
    )
    print(f"built {BUILD} ({BUILD.stat().st_size} bytes)")


def cmd_save(ns: argparse.Namespace) -> None:
    cmd_build(ns)
    kind = "Published" if ns.publish else "Saved"
    code, body = curl(
        [
            "-X", "POST",
            f"{API}/universes/v1/{UNIVERSE_ID}/places/{PLACE_ID}/versions?versionType={kind}",
            "-H", "Content-Type: application/octet-stream",
            "--data-binary", f"@{BUILD}",
        ],
        timeout=300,
    )
    if code >= 400:
        raise SystemExit(f"place upload -> HTTP {code}\n{body}")
    version = json.loads(body).get("versionNumber")
    print(f"{kind.lower()} place {PLACE_ID} as version {version}")
    LAST_VERSION.write_text(str(version))


def cmd_run(ns: argparse.Namespace) -> None:
    script = Path(ns.script).read_text()
    version = ns.version
    if version is None:
        version = LAST_VERSION.read_text().strip() if LAST_VERSION.exists() else None
    base = f"/cloud/v2/universes/{UNIVERSE_ID}/places/{PLACE_ID}"
    if version:
        base += f"/versions/{version}"
    task = api_json(
        "POST", f"{base}/luau-execution-session-tasks",
        {"script": script, "timeout": f"{ns.timeout}s"},
    )
    path = task["path"]
    deadline = time.time() + ns.timeout + 60
    while task.get("state") in ("QUEUED", "PROCESSING") and time.time() < deadline:
        time.sleep(2)
        task = api_json("GET", f"/cloud/v2/{path}")
    logs = api_json("GET", f"/cloud/v2/{path}/logs?maxPageSize=10000")
    lines: list[str] = []
    for chunk in logs.get("luauExecutionSessionTaskLogs", []):
        lines += chunk.get("messages", [])
    if ns.raw:
        print(json.dumps({"task": task, "logs": lines}))
        return
    if lines:
        print("--- logs ---")
        print("\n".join(lines))
    print(f"--- state: {task.get('state')} ---")
    if task.get("error"):
        print(json.dumps(task["error"], indent=2))
    results = task.get("output", {}).get("results")
    if results is not None:
        if ns.out:
            Path(ns.out).write_text(json.dumps(results[0] if len(results) == 1 else results))
            print(f"results written to {ns.out}")
        else:
            print(json.dumps(results, indent=2)[: ns.max_chars])
    if task.get("state") != "COMPLETE":
        sys.exit(1)


def cmd_place(ns: argparse.Namespace) -> None:
    """Shows the place's settings, or sets how many players one server holds."""
    path = f"/cloud/v2/universes/{UNIVERSE_ID}/places/{PLACE_ID}"
    if ns.server_size is not None:
        api_json("PATCH", f"{path}?updateMask=serverSize", {"serverSize": ns.server_size})
    place = api_json("GET", path)
    print(json.dumps({key: place.get(key) for key in ("displayName", "serverSize")}, indent=2))


def cmd_describe(ns: argparse.Namespace) -> None:
    """Prints the experience's description, or replaces it with a text file's contents.

    The game page shows the root place's description (the universe field ignores edits),
    and Roblox caps it at 1000 characters."""
    path = f"/cloud/v2/universes/{UNIVERSE_ID}/places/{PLACE_ID}"
    if ns.file:
        text = Path(ns.file).read_text().strip()
        if len(text) > 1000:
            raise SystemExit(f"description is {len(text)} characters; Roblox allows 1000")
        api_json("PATCH", f"{path}?updateMask=description", {"description": text})
    print(api_json("GET", path).get("description", ""))


def cmd_upload(ns: argparse.Namespace) -> None:
    file = Path(ns.file).resolve()
    mime = MIME.get(file.suffix.lower())
    if not mime:
        raise SystemExit(f"unknown content type for {file.suffix}")
    request = {
        "assetType": ns.type,
        "displayName": ns.name,
        "description": ns.desc or "Order Up! game asset",
        "creationContext": {"creator": {"groupId": GROUP_ID}},
    }
    code, body = curl(
        [
            "-X", "POST", f"{API}/assets/v1/assets",
            "--form-string", f"request={json.dumps(request)}",
            "-F", f"fileContent=@{file};type={mime}",
        ],
        timeout=300,
    )
    if code >= 400:
        raise SystemExit(f"asset upload -> HTTP {code}\n{body}")
    op = json.loads(body)
    if not op.get("done"):
        response = poll_operation(op["path"], f"upload {ns.name}")
    else:
        response = op.get("response", {})
    asset_id = response.get("assetId")
    print(json.dumps(response, indent=2))
    table = json.loads(UPLOADED.read_text()) if UPLOADED.exists() else {}
    table[ns.key or ns.name] = {
        "assetId": asset_id,
        "type": ns.type,
        "file": str(file.relative_to(ROOT)) if file.is_relative_to(ROOT) else file.name,
        "moderation": response.get("moderationResult", {}).get("moderationState"),
    }
    UPLOADED.write_text(json.dumps(table, indent=2) + "\n")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawTextHelpFormatter)
    sub = parser.add_subparsers(dest="cmd", required=True)
    sub.add_parser("build").set_defaults(fn=cmd_build)
    save = sub.add_parser("save")
    save.add_argument("--publish", action="store_true")
    save.set_defaults(fn=cmd_save)
    run = sub.add_parser("run")
    run.add_argument("script")
    run.add_argument("--version")
    run.add_argument("--timeout", type=int, default=120)
    run.add_argument("--raw", action="store_true")
    run.add_argument("--out")
    run.add_argument("--max-chars", type=int, default=20000)
    run.set_defaults(fn=cmd_run)
    place = sub.add_parser("place")
    place.add_argument("--server-size", type=int, help="players per server (the plaza is sized by this)")
    place.set_defaults(fn=cmd_place)
    desc = sub.add_parser("describe")
    desc.add_argument("--file", help="replace the description with this file's text")
    desc.set_defaults(fn=cmd_describe)
    up = sub.add_parser("upload")
    up.add_argument("--type", required=True)
    up.add_argument("--name", required=True)
    up.add_argument("--file", required=True)
    up.add_argument("--desc")
    up.add_argument("--key")
    up.set_defaults(fn=cmd_upload)
    ns = parser.parse_args()
    ns.fn(ns)


if __name__ == "__main__":
    main()
