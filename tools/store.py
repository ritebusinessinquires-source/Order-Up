#!/usr/bin/env python3
"""Creates the Robux products and game passes in assets/store.json on Roblox.

    python3 tools/store.py            create whatever is missing, then write the ids
    python3 tools/store.py --update   also bring names, descriptions, prices and icons of
                                      the existing ones in line with assets/store.json
    python3 tools/store.py --icons    only send the icons again (after tools/art/store.mjs);
                                      creates nothing and leaves the ids alone
    python3 tools/store.py --list     only show what the experience has

Works on the test experience unless --target live is given, like tools/oc.py. The ids
in assets/store_ids.json are the live experience's: only write them from a live run.

Things are matched by name, so running it twice creates nothing twice. Ids are written
to assets/store_ids.json; tools/gen_store.py turns the catalogue and the ids into
src/shared/Store.luau. Icons come from tools/art/store.mjs.

Uses the Open Cloud developer-products (v2) and game-passes (v1) APIs, which need an API
key with developer-product:read/write and game-pass:read/write on the experience.
"""
from __future__ import annotations

import json
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import oc  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
CATALOGUE = ROOT / "assets" / "store.json"
IDS = ROOT / "assets" / "store_ids.json"
ICONS = ROOT / "assets" / "images" / "store"

KINDS = {
    "products": {
        "base": f"/developer-products/v2/universes/{oc.UNIVERSE_ID}/developer-products",
        "list_key": "developerProducts",
        "id_key": "productId",
    },
    "passes": {
        "base": f"/game-passes/v1/universes/{oc.UNIVERSE_ID}/game-passes",
        "list_key": "gamePasses",
        "id_key": "gamePassId",
    },
}


def request(method: str, path: str, form: list[str] | None = None) -> tuple[int, str]:
    args = ["-X", method, oc.API + path] + (form or [])
    for attempt in range(6):
        code, body = oc.curl(args)
        if code == 429 or code >= 500:
            time.sleep(2 ** attempt)
            continue
        return code, body
    return code, body


def existing(kind: str) -> dict[str, dict]:
    spec = KINDS[kind]
    found: dict[str, dict] = {}
    token = ""
    while True:
        query = "?pageSize=50" + (f"&pageToken={token}" if token else "")
        code, body = request("GET", spec["base"] + "/creator" + query)
        if code != 200:
            raise SystemExit(f"listing {kind} -> HTTP {code}\n{body}")
        page = json.loads(body)
        for entry in page.get(spec["list_key"]) or []:
            found[entry["name"]] = entry
        token = page.get("nextPageToken") or ""
        if not token:
            return found


def form_for(entry: dict, with_icon: bool) -> list[str]:
    form = [
        "--form-string", f"name={entry['name']}",
        "--form-string", f"description={entry['description']}",
        "--form-string", f"price={entry['price']}",
        "--form-string", "isForSale=true",
    ]
    icon = ICONS / f"{entry['key']}.png"
    if with_icon and icon.exists():
        form += ["-F", f"imageFile=@{icon};type=image/png"]
    return form


def main() -> None:
    catalogue = json.loads(CATALOGUE.read_text())
    update = "--update" in sys.argv
    ids: dict[str, dict[str, int]] = {"products": {}, "passes": {}}
    for kind, spec in KINDS.items():
        have = existing(kind)
        if "--list" in sys.argv:
            for name, entry in have.items():
                price = (entry.get("priceInformation") or {}).get("defaultPriceInRobux")
                print(f"{'pass' if kind == 'passes' else 'product':8} {entry[spec['id_key']]:>14}  R${price}  for sale: {entry.get('isForSale')}  {name}")
            continue
        for entry in catalogue[kind]:
            found = have.get(entry["name"])
            if found:
                ids[kind][entry["key"]] = int(found[spec["id_key"]])
                if "--icons" in sys.argv:
                    icon = ICONS / f"{entry['key']}.png"
                    code, body = request(
                        "PATCH", f"{spec['base']}/{found[spec['id_key']]}", ["-F", f"imageFile=@{icon};type=image/png"]
                    )
                    if code not in (200, 204):
                        raise SystemExit(f"icon for {entry['name']} -> HTTP {code}\n{body}")
                    print(f"icon     {entry['name']}")
                    time.sleep(0.3)
                elif update:
                    code, body = request("PATCH", f"{spec['base']}/{found[spec['id_key']]}", form_for(entry, True))
                    if code not in (200, 204):
                        raise SystemExit(f"updating {entry['name']} -> HTTP {code}\n{body}")
                    print(f"updated  {entry['name']}")
                else:
                    print(f"exists   {entry['name']} ({found[spec['id_key']]})")
                continue
            if "--icons" in sys.argv:  # icons only ever go onto what is already there
                print(f"missing  {entry['name']}: no icon sent")
                continue
            code, body = request("POST", spec["base"], form_for(entry, True))
            if code != 200:
                raise SystemExit(f"creating {entry['name']} -> HTTP {code}\n{body}")
            created = json.loads(body)
            ids[kind][entry["key"]] = int(created[spec["id_key"]])
            print(f"created  {entry['name']} ({created[spec['id_key']]}) at R${entry['price']}")
            time.sleep(0.5)
    if "--list" not in sys.argv and "--icons" not in sys.argv:
        IDS.write_text(json.dumps(ids, indent=2) + "\n")
        print("wrote", IDS.relative_to(ROOT))


if __name__ == "__main__":
    main()
