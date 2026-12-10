"""Map art for tradebook.cc's map, from the WoW: Forever client on the maintainer's PC.

The art is Blizzard's, so it never goes into git: everything lives in a folder outside the repo
(default D:/Claude Code/tradebook-map-art, or --dir) and is uploaded to its own Cloudflare Pages
project (site/DEPLOY.md, "Map art"). The site shows it only while MAP_ART is on
(scripts/build_site.py); turning that off and deleting the project takes it down.

Steps (a guided checkpoint; docs in site/DEPLOY.md):
  1. python scripts/map_art.py list [build]
        Which tiles each map has, from Forever's UiMap / UiMapXMapArt / UiMapArt / UiMapArtTile /
        UiMapArtStyleLayer tables (wago.tools; the newest build by default), plus every explored-area
        overlay (WorldMapOverlay / WorldMapOverlayTile), so the maps come out fully revealed.
        Writes tiles.txt (TACTTool's list format: fileDataID;output name) and maps.json.
  2. TACTTool -p wowf -d "E:/Blizzard/World of Warcraft" -m list -i tiles.txt -o raw
        (run in that folder) pulls the tiles out of the local client (wowdev/TACTSharp).
  3. python scripts/map_art.py build
        Joins each map's tiles, paints every overlay at its place (the revealed map), crops it to
        the map's size and writes web/<uiMapID>.webp plus web/maps.json.

Run it with plain `python` (not -I): Pillow, which reads the game's BLP images, is a user package.
Maps: the two continents, every zone and city (Forever's new areas too) and Darkspear Islands;
not the Azeroth world map, the battlegrounds or the one-tile duplicate maps.
"""
import csv
import io
import json
import os
import sys
import time
import urllib.request

DEFAULT_DIR = "D:/Claude Code/tradebook-map-art"
UA = {"User-Agent": "tradebook-data-updater"}
CONTINENTS = {1414, 1415}  # Kalimdor, Eastern Kingdoms
EXTRA = {2524}  # Darkspear Islands (an "orphan" map in the data, but a real place with NPCs)


def fetch(url):
    req = urllib.request.Request(url, headers=UA)
    with urllib.request.urlopen(req, timeout=120) as resp:
        return resp.read().decode("utf-8")


def table(name, build):
    return list(csv.DictReader(io.StringIO(fetch("https://wago.tools/db2/%s/csv?build=%s" % (name, build)))))


def latest_build():
    builds = json.loads(fetch("https://wago.tools/api/builds"))
    return max((b["version"] for b in builds.get("wowf", [])), key=lambda v: [int(x) for x in v.split(".")])


def wanted(m):
    """Maps that get art: continents, zones under a continent or the world, and EXTRA."""
    mid, kind, parent = int(m["ID"]), int(m["Type"]), int(m["ParentUiMapID"])
    if mid in CONTINENTS or mid in EXTRA:
        return True
    return kind == 3 and parent in CONTINENTS | {947}


def cmd_list(folder, build):
    build = build or latest_build()
    maps = {int(r["ID"]): r for r in table("UiMap", build)}
    xart = {}
    for r in table("UiMapXMapArt", build):
        if int(r["PhaseID"] or 0) == 0:
            xart.setdefault(int(r["UiMapID"]), int(r["UiMapArtID"]))
    style = {int(r["ID"]): int(r["UiMapArtStyleID"]) for r in table("UiMapArt", build)}
    layers = {int(r["UiMapArtStyleID"]): r for r in table("UiMapArtStyleLayer", build) if r["LayerIndex"] == "0"}
    tiles = {}
    for r in table("UiMapArtTile", build):
        if r["LayerIndex"] == "0":
            tiles.setdefault(int(r["UiMapArtID"]), []).append((int(r["RowIndex"]), int(r["ColIndex"]), int(r["FileDataID"])))
    overlays = {}
    for r in table("WorldMapOverlay", build):
        if int(r["PlayerConditionID"] or 0) == 0:
            overlays.setdefault(int(r["UiMapArtID"]), []).append(r)
    otiles = {}
    for r in table("WorldMapOverlayTile", build):
        if r["LayerIndex"] == "0":
            otiles.setdefault(int(r["WorldMapOverlayID"]), []).append((int(r["RowIndex"]), int(r["ColIndex"]), int(r["FileDataID"])))
    out, lines = {}, []
    for mid, m in sorted(maps.items()):
        art = xart.get(mid)
        if not wanted(m) or art is None or not tiles.get(art):
            continue
        layer = layers[style[art]]
        ts = sorted(tiles[art])
        out[str(mid)] = {"name": m["Name_lang"], "type": int(m["Type"]), "parent": int(m["ParentUiMapID"]),
                         "width": int(layer["LayerWidth"]), "height": int(layer["LayerHeight"]),
                         "tile": [int(layer["TileWidth"]), int(layer["TileHeight"])],
                         "rows": max(t[0] for t in ts) + 1, "cols": max(t[1] for t in ts) + 1}
        for row, col, fdid in ts:
            lines.append("%d;%d/%d_%d.blp" % (fdid, mid, row, col))
        # Explored-area overlays: a texture of width x height at (x, y), cut into 256 px tiles.
        ovs = []
        for o in sorted(overlays.get(art, []), key=lambda o: int(o["ID"])):
            oid, ot = int(o["ID"]), sorted(otiles.get(int(o["ID"]), []))
            if not ot:
                continue
            ovs.append({"id": oid, "x": int(o["OffsetX"]), "y": int(o["OffsetY"]), "w": int(o["TextureWidth"]),
                        "h": int(o["TextureHeight"]), "rows": max(t[0] for t in ot) + 1, "cols": max(t[1] for t in ot) + 1})
            for row, col, fdid in ot:
                lines.append("%d;%d/o%d_%d_%d.blp" % (fdid, mid, oid, row, col))
        out[str(mid)]["overlays"] = ovs
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, "tiles.txt"), "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    with open(os.path.join(folder, "maps.json"), "w", encoding="utf-8", newline="\n") as f:
        json.dump({"build": build, "maps": out}, f, indent=1)
    print("build %s: %d maps, %d overlays, %d tiles -> %s" % (build, len(out), sum(len(m["overlays"]) for m in out.values()),
                                                             len(lines), os.path.join(folder, "tiles.txt")))


def cmd_build(folder):
    from PIL import Image  # user package; see the top of this file

    info = json.load(open(os.path.join(folder, "maps.json"), encoding="utf-8"))
    web = os.path.join(folder, "web")
    os.makedirs(web, exist_ok=True)
    done, missing, total = {}, [], 0
    for mid, m in info["maps"].items():
        tw, th = m["tile"]
        canvas = Image.new("RGBA", (m["cols"] * tw, m["rows"] * th))
        ok = True
        for row in range(m["rows"]):
            for col in range(m["cols"]):
                path = os.path.join(folder, "raw", mid, "%d_%d.blp" % (row, col))
                if not os.path.exists(path):
                    missing.append(path)
                    ok = False
                    continue
                with Image.open(path) as tile:
                    canvas.paste(tile.convert("RGBA"), (col * tw, row * th))
        # The revealed map: every explored-area overlay over the base art, with its transparency.
        for o in m.get("overlays", []):
            for row in range(o["rows"]):
                for col in range(o["cols"]):
                    path = os.path.join(folder, "raw", mid, "o%d_%d_%d.blp" % (o["id"], row, col))
                    if not os.path.exists(path):
                        missing.append(path)
                        ok = False
                        continue
                    with Image.open(path) as tile:
                        part = tile.convert("RGBA").crop((0, 0, min(256, o["w"] - col * 256), min(256, o["h"] - row * 256)))
                        canvas.alpha_composite(part, (o["x"] + col * 256, o["y"] + row * 256))
        if not ok:
            continue
        canvas = canvas.crop((0, 0, m["width"], m["height"])).convert("RGB")
        out = os.path.join(web, "%s.webp" % mid)
        canvas.save(out, "WEBP", quality=82, method=6)
        total += os.path.getsize(out)
        done[mid] = {"name": m["name"], "w": m["width"], "h": m["height"]}
    with open(os.path.join(web, "maps.json"), "w", encoding="utf-8", newline="\n") as f:
        json.dump({"build": info["build"], "made": time.strftime("%Y-%m-%d"), "maps": done}, f, indent=1)
    print("%d maps written to %s (%.1f MB)" % (len(done), web, total / 1048576))
    if missing:
        print("%d tiles missing (first: %s): run TACTTool again" % (len(missing), missing[0]))
        sys.exit(1)


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    folder = DEFAULT_DIR
    for a in sys.argv[1:]:
        if a.startswith("--dir="):
            folder = a[len("--dir="):]
    if not args or args[0] not in ("list", "build"):
        sys.exit(__doc__)
    if args[0] == "list":
        cmd_list(folder, args[1] if len(args) > 1 else None)
    else:
        cmd_build(folder)


if __name__ == "__main__":
    main()
