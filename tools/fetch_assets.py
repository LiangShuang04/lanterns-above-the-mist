#!/usr/bin/env python3
"""Fetch the pinned CC0 scans from Poly Haven into assets/polyhaven/ (not committed).

Every file is pinned by URL, size and md5 in the committed tools/cc0_pins.json (taken from
Poly Haven's /files/<slug> API). A download whose md5 does not match is deleted and the
script fails loudly (exit 1). The whole tree must stay under budget_bytes (1 GiB).

Usage: python3 tools/fetch_assets.py            (skips files that already exist and match)
Terrain textures are also packed the way Terrain3D wants them:
  <slug>_alb_h.png  = albedo RGB + height A,   <slug>_nrm_r.png = OpenGL normal RGB + roughness A.
Models get a lighter <slug>_lite.gltf from gltfpack (meshoptimizer).
Needs Pillow for the packing step (pip install pillow) and gltfpack (npm i -g gltfpack).
"""
import hashlib
import json
import re
import sys
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent / "assets" / "polyhaven"
PINS = Path(__file__).resolve().parent / "cc0_pins.json"
UA = {"User-Agent": "xianxia-game-asset-fetch/1.0"}
TEXTURES = {  # slug: real width in metres of one tile
    "coast_sand_01": 3, "rocky_terrain_02": 4, "dry_ground_rocks": 3,
    "concrete_wall_008": 2.7, "rusty_metal_02": 1, "corrugated_iron": 1.1,
    "denim_fabric": 0.3, "cotton_jersey": 0.3,
    "forrest_ground_01": 4, "rock_face_03": 4, "leafy_grass": 3,
    "brown_mud_leaves_01": 3, "monastery_stone_floor": 3,
    "mossy_rock": 1.5, "weathered_brown_planks": 1, "pine_bark": 1,
    "marble_01": 1.5, "rough_linen": 0.5, "metal_plate": 1,
    "brown_leather": 0.5, "fabric_leather_02": 0.5,
    # Story 001 CC0 scans
    "forest_floor": 4, "forest_leaves_02": 3, "japanese_stone_wall": 2.7,
    "mossy_stone_wall": 2, "worn_mossy_plasterwall": 2, "grey_roof_tiles_02": 2,
    "mossy_cobblestone": 2, "cliff_side": 4, "rock_face_04": 4, "mud_forest": 3,
    "snow_02": 3, "dry_decay_leaves": 3,
}
TERRAIN = ["coast_sand_01", "dry_ground_rocks", "forrest_ground_01", "rock_face_03", "leafy_grass",
           "brown_mud_leaves_01", "monastery_stone_floor",
           "forest_floor", "forest_leaves_02", "rock_face_04", "mud_forest", "snow_02",
           "dry_decay_leaves"]
SKIES = ["wasteland_clouds_puresky"]
# Scans are far denser than a game needs (a 30 cm stone has 15k triangles): gltfpack
# (meshoptimizer) writes a lighter <slug>_lite.gltf next to each, keeping the original textures.
LITE = {"rock_07": 0.06, "namaqualand_boulder_02": 0.05, "dead_tree_trunk": 0.04, "dry_branches_medium_01": 0.3,
        "concrete_road_barrier": 0.05, "metal_jerrycan": 0.12,
        "boulder_01": 0.06, "rock_face_01": 0.05, "mountainside": 0.04, "rock_moss_set_02": 0.06,
        "tree_stump_01": 0.06, "root_cluster_01": 0.08, "moss_01": 0.10, "shrub_03": 0.15,
        "grass_medium_02": 0.20, "nettle_plant": 0.15, "periwinkle_plant": 0.15,
        "pine_sapling_small": 0.04, "wooden_lantern_01": 0.15, "ceramic_vase_02": 0.15,
        "brass_pot_01": 0.15, "wooden_bucket_01": 0.15, "stone_fire_pit": 0.08}
MODELS = ["rock_07", "namaqualand_boulder_02", "dead_tree_trunk", "dry_branches_medium_01", "old_tyre",
          "Barrel_01", "metal_jerrycan", "concrete_road_barrier", "covered_car", "weed_plant_02", "shrub_04", "shrub_02",
          "fern_02", "rock_moss_set_01", "namaqualand_cliff_01", "grass_medium_01",
          "boulder_01", "rock_face_01", "mountainside", "rock_moss_set_02", "tree_stump_01",
          "root_cluster_01", "moss_01", "shrub_03", "grass_medium_02", "nettle_plant",
          "periwinkle_plant", "pine_sapling_small", "wooden_lantern_01", "ceramic_vase_02",
          "brass_pot_01", "wooden_bucket_01", "stone_fire_pit"]
MAX_BYTES = 1024 * 1024 * 1024
MD5_RE = re.compile(r"^[0-9a-f]{32}$")


class PinError(Exception):
    pass


def get(url):
    for attempt in range(3):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=60) as r:
                return r.read()
        except Exception as e:  # noqa: BLE001
            if attempt == 2:
                raise
            print("  retry", url, e)


def md5_of(path: Path) -> str:
    h = hashlib.md5()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def safe_rel(rel: str) -> Path:
    p = Path(rel)
    if not rel or p.is_absolute() or re.match(r"^[A-Za-z]:", rel) or ".." in p.parts:
        raise PinError("unsafe path in %s: %r" % (PINS.name, rel))
    return p


def load_pins():
    try:
        data = json.loads(PINS.read_text(encoding="utf-8"))
    except Exception as exc:  # noqa: BLE001
        raise PinError("cannot read %s: %s" % (PINS, exc))
    files = data.get("files") if isinstance(data, dict) else None
    if not isinstance(files, dict) or not files:
        raise PinError("%s has no 'files' mapping" % PINS)
    budget = data.get("budget_bytes", MAX_BYTES)
    if not isinstance(budget, (int, float)) or budget <= 0:
        raise PinError("%s has an invalid budget_bytes" % PINS)
    for rel, entry in files.items():
        safe_rel(rel)
        if not isinstance(entry, dict):
            raise PinError("bad pin for %s" % rel)
        url = entry.get("url")
        md5 = entry.get("md5")
        size = entry.get("size")
        if not isinstance(url, str) or not url.startswith("https://dl.polyhaven.org/"):
            raise PinError("bad url for %s: %r" % (rel, url))
        if not isinstance(md5, str) or not MD5_RE.match(md5):
            raise PinError("bad md5 for %s: %r" % (rel, md5))
        if not isinstance(size, int) or size < 0:
            raise PinError("bad size for %s" % rel)
    return files, int(budget)


def check_expected(files):
    expected = []
    for slug in TEXTURES:
        for suffix, ext in (("diff", "jpg"), ("nor_gl", "jpg"), ("arm", "jpg"), ("disp", "png")):
            expected.append("textures/%s/%s_%s_1k.%s" % (slug, slug, suffix, ext))
    for slug in MODELS:
        expected.append("models/%s/%s_1k.gltf" % (slug, slug))
    for slug in SKIES:
        expected.append("hdri/%s_2k.hdr" % slug)
    for slug in LITE:
        if slug not in MODELS:
            raise PinError("lite ratio for unknown model %s" % slug)
    missing = [rel for rel in expected if rel not in files]
    if missing:
        raise PinError("not pinned in %s: %s" % (PINS.name, ", ".join(missing[:5])))


def download(rel: str, entry: dict) -> int:
    dest = ROOT / safe_rel(rel)
    md5 = entry["md5"]
    if dest.exists():
        if md5_of(dest) == md5:
            return 0
        print("  md5 mismatch on existing %s: deleting" % rel)
        dest.unlink()
    dest.parent.mkdir(parents=True, exist_ok=True)
    try:
        data = get(entry["url"])
    except Exception as exc:  # noqa: BLE001
        raise PinError("download failed for %s (%s): %s" % (rel, entry["url"], exc))
    dest.write_bytes(data)
    got = md5_of(dest)
    if got != md5:
        dest.unlink()
        raise PinError("md5 mismatch for %s: expected %s, got %s (download deleted)" % (rel, md5, got))
    print("  ", rel, "%.1f MB" % (len(data) / 1e6))
    return len(data)


def pack_terrain(slug):
    from PIL import Image
    d = ROOT / "textures" / slug
    out_a, out_n = d / f"{slug}_alb_h.png", d / f"{slug}_nrm_r.png"
    if out_a.exists() and out_n.exists():
        return
    disp = next(d.glob(f"{slug}_disp_1k.png"))
    alb = Image.open(next(d.glob(f"{slug}_diff_1k.jpg"))).convert("RGB")
    h = Image.open(disp).convert("L").resize(alb.size)
    Image.merge("RGBA", (*alb.split(), h)).save(out_a)
    nrm = Image.open(next(d.glob(f"{slug}_nor_gl_1k.jpg"))).convert("RGB")
    rough = Image.open(next(d.glob(f"{slug}_arm_1k.jpg"))).convert("RGB").split()[1].resize(nrm.size)
    Image.merge("RGBA", (*nrm.split(), rough)).save(out_n)
    print("   packed", slug)


def trim_sheet():
    """One texture set for the ruins: concrete on the left half, rust on the right, so a
    ruin and its rebar share one material and draw in one call."""
    from PIL import Image
    out = ROOT / "textures" / "trim_ruin"
    if (out / "trim_ruin_arm.png").exists():
        return
    out.mkdir(parents=True, exist_ok=True)
    for kind in ("diff", "nor_gl", "arm"):
        sheet = Image.new("RGB", (2048, 1024))
        for i, slug in enumerate(("concrete_wall_008", "rusty_metal_02")):
            img = Image.open(next((ROOT / "textures" / slug).glob(f"{slug}_{kind}_1k.jpg"))).convert("RGB").resize((1024, 1024))
            sheet.paste(img, (i * 1024, 0))
        sheet.save(out / f"trim_ruin_{kind}.png")
    print("   trim sheet")


def lite(slug, ratio):
    import subprocess
    base = ROOT / "models" / slug
    out = base / f"{slug}_lite.gltf"
    if out.exists():
        return
    subprocess.run(["gltfpack", "-i", str(base / f"{slug}_1k.gltf"), "-o", str(out), "-si", str(ratio),
                    "-noq", "-tr", "-kn", "-km"], check=True, stdout=subprocess.DEVNULL)
    print("   lite", slug, ratio)


def dir_bytes(root: Path) -> int:
    total = 0
    if root.exists():
        for p in root.rglob("*"):
            if p.is_file():
                try:
                    total += p.stat().st_size
                except OSError:
                    pass
    return total


def main():
    try:
        files, budget = load_pins()
        check_expected(files)
        pinned = sum(int(e.get("size", 0)) for e in files.values())
        if pinned > budget:
            raise PinError("pinned downloads total %.1f MB, over the %.0f MB budget"
                           % (pinned / 1e6, budget / 1e6))
        print("pinned files: %d (%.1f MB)" % (len(files), pinned / 1e6))
        for rel in sorted(files):
            download(rel, files[rel])
    except PinError as exc:
        print("error: %s" % exc, file=sys.stderr)
        return 1
    try:
        for s in TERRAIN:
            print("pack", s)
            pack_terrain(s)
        trim_sheet()
        for s, r in LITE.items():
            lite(s, r)
    except Exception as exc:  # noqa: BLE001
        print("error: %s" % exc, file=sys.stderr)
        return 1
    total = dir_bytes(ROOT)
    if total > budget:
        print("error: assets/polyhaven is %.1f MB, over the %.0f MB budget"
              % (total / 1e6, budget / 1e6), file=sys.stderr)
        return 1
    print(f"done: {total / 1e6:.1f} MB in {ROOT}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
