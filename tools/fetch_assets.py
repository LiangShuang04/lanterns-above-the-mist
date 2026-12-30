#!/usr/bin/env python3
"""Fetch the pinned CC0 scans from Poly Haven into assets/polyhaven/ (not committed, ~52 MB).

Usage: python3 tools/fetch_assets.py            (skips files that already exist)
Terrain textures are also packed the way Terrain3D wants them:
  <slug>_alb_h.png  = albedo RGB + height A,   <slug>_nrm_r.png = OpenGL normal RGB + roughness A.
Needs Pillow for the packing step (pip install pillow) and gltfpack (npm i -g gltfpack).
"""
import json, os, sys, urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent / "assets" / "polyhaven"
UA = {"User-Agent": "wasteland-game-asset-fetch/1.0"}
TEXTURES = {  # slug: real width in metres of one tile
    "coast_sand_01": 3, "rocky_terrain_02": 4, "dry_ground_rocks": 3,
    "concrete_wall_008": 2.7, "rusty_metal_02": 1, "corrugated_iron": 1.1,
    "denim_fabric": 0.3, "cotton_jersey": 0.3,
    "forrest_ground_01": 4, "rock_face_03": 4, "leafy_grass": 3,
    "brown_mud_leaves_01": 3, "monastery_stone_floor": 3,
    "mossy_rock": 1.5, "weathered_brown_planks": 1, "pine_bark": 1,
    "marble_01": 1.5, "rough_linen": 0.5, "metal_plate": 1,
    "brown_leather": 0.5, "fabric_leather_02": 0.5,
}
TERRAIN = ["coast_sand_01", "dry_ground_rocks", "forrest_ground_01", "rock_face_03", "leafy_grass",
           "brown_mud_leaves_01", "monastery_stone_floor"]
SKIES = ["wasteland_clouds_puresky"]
# Scans are far denser than a game needs (a 30 cm stone has 15k triangles): gltfpack
# (meshoptimizer) writes a lighter <slug>_lite.gltf next to each, keeping the original textures.
LITE = {"rock_07": 0.06, "namaqualand_boulder_02": 0.05, "dead_tree_trunk": 0.04, "dry_branches_medium_01": 0.3,
        "concrete_road_barrier": 0.05, "metal_jerrycan": 0.12}
MODELS = ["rock_07", "namaqualand_boulder_02", "dead_tree_trunk", "dry_branches_medium_01", "old_tyre",
          "Barrel_01", "metal_jerrycan", "concrete_road_barrier", "covered_car", "weed_plant_02", "shrub_04", "shrub_02",
          "fern_02", "rock_moss_set_01", "namaqualand_cliff_01", "grass_medium_01"]


def get(url):
    for attempt in range(3):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=60) as r:
                return r.read()
        except Exception as e:  # noqa: BLE001
            if attempt == 2:
                raise
            print("  retry", url, e)


def save(url, dest: Path):
    if dest.exists():
        return
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_bytes(get(url))
    print("  ", dest.relative_to(ROOT), f"{dest.stat().st_size / 1e6:.1f} MB")


def files(slug):
    return json.loads(get("https://api.polyhaven.com/files/" + slug))


def texture(slug):
    f = files(slug)
    for key, name in (("Diffuse", "diff"), ("nor_gl", "nor_gl"), ("arm", "arm"), ("Displacement", "disp")):
        fmt = "jpg" if key != "Displacement" else "png"
        entry = f[key]["1k"].get(fmt) or f[key]["1k"]["jpg"]
        save(entry["url"], ROOT / "textures" / slug / f"{slug}_{name}_1k.{entry['url'].rsplit('.', 1)[1]}")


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


def sky(slug):
    save(files(slug)["hdri"]["2k"]["hdr"]["url"], ROOT / "hdri" / f"{slug}_2k.hdr")


def model(slug):
    g = files(slug)["gltf"]["1k"]["gltf"]
    base = ROOT / "models" / slug
    save(g["url"], base / f"{slug}_1k.gltf")
    for rel, v in g["include"].items():
        save(v["url"], base / rel)


def lite(slug, ratio):
    import subprocess
    base = ROOT / "models" / slug
    out = base / f"{slug}_lite.gltf"
    if out.exists():
        return
    subprocess.run(["gltfpack", "-i", str(base / f"{slug}_1k.gltf"), "-o", str(out), "-si", str(ratio),
                    "-noq", "-tr", "-kn", "-km"], check=True, stdout=subprocess.DEVNULL)
    print("   lite", slug, ratio)


def main():
    for s in TEXTURES:
        print("tex", s); texture(s)
    for s in TERRAIN:
        pack_terrain(s)
    trim_sheet()
    for s in SKIES:
        print("sky", s); sky(s)
    for s in MODELS:
        print("model", s); model(s)
    for s, r in LITE.items():
        lite(s, r)
    total = sum(p.stat().st_size for p in ROOT.rglob("*") if p.is_file())
    print(f"done: {total / 1e6:.1f} MB in {ROOT}")


if __name__ == "__main__":
    sys.exit(main())
