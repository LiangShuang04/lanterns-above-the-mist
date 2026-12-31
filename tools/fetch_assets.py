#!/usr/bin/env python3
"""Fetch the pinned CC0 scans from Poly Haven into assets/polyhaven/ (not committed).

Every file is pinned by URL, size and md5 in the committed tools/cc0_pins.json (taken from
Poly Haven's /files/<slug> API). A download whose md5 does not match is deleted and the
script fails loudly (exit 1). The whole tree must stay under budget_bytes (1 GiB).
The "decals" section pins ambientCG CC0 leak zips by URL (host must be exactly
ambientcg.com), size and sha256; only <name>_Color.png and <name>_NormalGL.png are
extracted to assets/polyhaven/decals/<id>/ (id = part before _1K). Mismatches fail before
the zip is opened, and zips count against the same budget.

Usage: python3 tools/fetch_assets.py            (skips files that already exist and match)
Terrain textures are also packed the way Terrain3D wants them:
  <slug>_alb_h.png  = albedo RGB + height A,   <slug>_nrm_r.png = OpenGL normal RGB + roughness A.
Models get a lighter <slug>_lite.gltf from gltfpack (meshoptimizer); leaf alpha
(alphaMode/alphaCutoff) is copied back from the source glTF because gltfpack drops it.
Needs Pillow for the packing step (pip install pillow) and gltfpack (npm i -g gltfpack).
"""
import hashlib
import json
import re
import sys
import tempfile
import urllib.parse
import urllib.request
import zipfile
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
    "snow_02": 3, "dry_decay_leaves": 3, "rock_08": 2,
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
        "fir_sapling": 0.025, "fir_sapling_medium": 0.007,
        "pine_sapling_small": 0.04, "ceramic_vase_02": 0.15,
        "brass_pot_01": 0.15, "wooden_bucket_01": 0.15, "stone_fire_pit": 0.08}
# Sapling scans have hundreds of thousands of triangles; the in-game lod targets this many
# triangles across the whole _lite.gltf (about 8-15k) regardless of the ratio above.
LITE_TRI_TARGET = {"fir_sapling": 12000, "fir_sapling_medium": 12000, "pine_sapling_small": 12000}
MODELS = ["rock_07", "namaqualand_boulder_02", "dead_tree_trunk", "dry_branches_medium_01", "old_tyre",
          "Barrel_01", "metal_jerrycan", "concrete_road_barrier", "covered_car", "weed_plant_02", "shrub_04", "shrub_02",
          "fern_02", "rock_moss_set_01", "namaqualand_cliff_01", "grass_medium_01",
          "boulder_01", "rock_face_01", "mountainside", "rock_moss_set_02", "tree_stump_01",
          "root_cluster_01", "moss_01", "shrub_03", "grass_medium_02", "nettle_plant",
          "periwinkle_plant", "fir_sapling", "fir_sapling_medium", "pine_sapling_small", "ceramic_vase_02",
          "brass_pot_01", "wooden_bucket_01", "stone_fire_pit"]
MAX_BYTES = 1024 * 1024 * 1024
MD5_RE = re.compile(r"^[0-9a-f]{32}$")
SHA256_RE = re.compile(r"^[0-9a-f]{64}$")
DECAL_NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_-]*_1K-PNG$")
DECAL_IDS = ["Leaking012A", "Leaking016A", "Leaking019C"]  # ScanDecals.IDS
DECAL_HOST = "ambientcg.com"
DECAL_SUFFIXES = ["Color.png", "NormalGL.png"]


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


def sha256_of(path: Path) -> str:
    h = hashlib.sha256()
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
    decals_raw = data.get("decals", {})
    if not isinstance(decals_raw, dict):
        raise PinError("%s has an invalid 'decals' section" % PINS)
    decals = {}
    for name, entry in decals_raw.items():
        if not isinstance(name, str) or not DECAL_NAME_RE.match(name):
            raise PinError("bad decal pin name: %r" % (name,))
        if not isinstance(entry, dict):
            raise PinError("bad pin for decal %s" % name)
        url = entry.get("url")
        sha = entry.get("sha256")
        size = entry.get("size")
        if not isinstance(url, str):
            raise PinError("bad url for decal %s: %r" % (name, url))
        parts = urllib.parse.urlsplit(url)
        if (parts.scheme != "https" or parts.netloc != DECAL_HOST or parts.path != "/get"
                or parts.query != "file=%s.zip" % name):
            raise PinError("bad url for decal %s: %r (want https://%s/get?file=%s.zip)"
                           % (name, url, DECAL_HOST, name))
        if not isinstance(sha, str) or not SHA256_RE.match(sha):
            raise PinError("bad sha256 for decal %s: %r" % (name, sha))
        if not isinstance(size, int) or size <= 0:
            raise PinError("bad size for decal %s" % name)
        decals[name] = entry
    return files, decals, int(budget)


def check_expected(files, decals):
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
    for decal_id in DECAL_IDS:
        if "%s_1K-PNG" % decal_id not in decals:
            raise PinError("decal not pinned in %s: %s_1K-PNG" % (PINS.name, decal_id))


def pinned_bytes(files, decals) -> int:
    return (sum(int(e.get("size", 0)) for e in files.values())
            + sum(int(e.get("size", 0)) for e in decals.values()))


def decal_id(name: str) -> str:
    return name.split("_1K", 1)[0]


def download_decal(name: str, entry: dict) -> int:
    did = decal_id(name)
    if not did or not DECAL_NAME_RE.match(name):
        raise PinError("bad decal pin name: %r" % (name,))
    dest_dir = ROOT / "decals" / safe_rel(did)
    targets = [dest_dir / ("%s_%s" % (name, suffix)) for suffix in DECAL_SUFFIXES]
    if all(t.exists() for t in targets):
        return 0
    size = entry["size"]
    sha = entry["sha256"]
    try:
        data = get(entry["url"])
    except Exception as exc:  # noqa: BLE001
        raise PinError("download failed for decal %s (%s): %s" % (name, entry["url"], exc))
    if len(data) != size:
        raise PinError("size mismatch for %s: expected %d, got %d (download discarded)" % (name, size, len(data)))
    got = hashlib.sha256(data).hexdigest()
    if got != sha:
        raise PinError("sha256 mismatch for %s: expected %s, got %s (download discarded)" % (name, sha, got))
    members = {}
    with tempfile.TemporaryDirectory() as tmp:
        zpath = Path(tmp) / (name + ".zip")
        zpath.write_bytes(data)
        try:
            with zipfile.ZipFile(zpath) as zf:
                for suffix in DECAL_SUFFIXES:
                    member = "%s_%s" % (name, suffix)
                    try:
                        info = zf.getinfo(member)
                    except KeyError:
                        raise PinError("missing member %s in %s zip (nothing extracted)" % (member, name))
                    if info.is_dir():
                        raise PinError("bad member %s in %s zip (nothing extracted)" % (member, name))
                    members[suffix] = zf.read(info)
        except zipfile.BadZipFile as exc:
            raise PinError("bad zip for %s: %s (nothing extracted)" % (name, exc))
    dest_dir.mkdir(parents=True, exist_ok=True)
    for suffix in DECAL_SUFFIXES:
        target = dest_dir / ("%s_%s" % (name, suffix))
        part = target.with_name(target.name + ".part")
        part.write_bytes(members[suffix])
        part.replace(target)
    print("  decals/%s %s (%.1f MB zip)" % (did, name, len(data) / 1e6))
    return len(data)


def fetch_decals(decals) -> int:
    total = 0
    for name in sorted(decals):
        total += download_decal(name, decals[name])
    return total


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


def _pack_source(slug: str, suffix: str, ext: str) -> Path:
    p = ROOT / "textures" / slug / ("%s_%s_1k.%s" % (slug, suffix, ext))
    if not p.is_file():
        raise PinError("missing file %s (needed to pack %s)" % (p, slug))
    return p


def pack_terrain(slug):
    from PIL import Image
    d = ROOT / "textures" / slug
    out_a, out_n = d / f"{slug}_alb_h.png", d / f"{slug}_nrm_r.png"
    if out_a.exists() and out_n.exists():
        return
    disp = _pack_source(slug, "disp", "png")
    alb = Image.open(_pack_source(slug, "diff", "jpg")).convert("RGB")
    h = Image.open(disp).convert("L").resize(alb.size)
    Image.merge("RGBA", (*alb.split(), h)).save(out_a)
    nrm = Image.open(_pack_source(slug, "nor_gl", "jpg")).convert("RGB")
    rough = Image.open(_pack_source(slug, "arm", "jpg")).convert("RGB").split()[1].resize(nrm.size)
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
            img = Image.open(_pack_source(slug, kind, "jpg")).convert("RGB").resize((1024, 1024))
            sheet.paste(img, (i * 1024, 0))
        sheet.save(out / f"trim_ruin_{kind}.png")
    print("   trim sheet")


def gltf_triangles(path: Path) -> int:
    """Triangle count of a .gltf from its accessor metadata; 0 when it cannot be read."""
    try:
        doc = json.loads(path.read_text(encoding="utf-8"))
    except Exception:  # noqa: BLE001
        return 0
    if not isinstance(doc, dict):
        return 0
    meshes = doc.get("meshes")
    accessors = doc.get("accessors")
    if not isinstance(meshes, list) or not isinstance(accessors, list):
        return 0
    total = 0
    for mesh in meshes:
        if not isinstance(mesh, dict):
            continue
        for prim in mesh.get("primitives", []) or []:
            if not isinstance(prim, dict):
                continue
            acc = None
            idx = prim.get("indices")
            if isinstance(idx, int) and 0 <= idx < len(accessors):
                acc = accessors[idx]
            else:
                attrs = prim.get("attributes")
                if isinstance(attrs, dict):
                    pos = attrs.get("POSITION")
                    if isinstance(pos, int) and 0 <= pos < len(accessors):
                        acc = accessors[pos]
            if isinstance(acc, dict) and isinstance(acc.get("count"), int):
                total += acc["count"] // 3
    return total


def keep_leaf_alpha(src: Path, out: Path) -> None:
    """Copy alphaMode/alphaCutoff (and doubleSided) from the source glTF materials back onto
    gltfpack's output: gltfpack 1.3 drops alphaMode, which turns cut-out leaves opaque."""
    try:
        sdoc = json.loads(src.read_text(encoding="utf-8"))
        odoc = json.loads(out.read_text(encoding="utf-8"))
    except Exception:  # noqa: BLE001
        return
    if not isinstance(sdoc, dict) or not isinstance(odoc, dict):
        return
    smats = sdoc.get("materials")
    omats = odoc.get("materials")
    if not isinstance(smats, list) or not isinstance(omats, list):
        return
    by_name = {}
    for m in smats:
        if isinstance(m, dict) and isinstance(m.get("name"), str):
            by_name[m["name"]] = m
    changed = False
    for i, m in enumerate(omats):
        if not isinstance(m, dict):
            continue
        name = m.get("name")
        sm = by_name.get(name) if isinstance(name, str) else None
        if sm is None and i < len(smats) and isinstance(smats[i], dict):
            sm = smats[i]
        if not isinstance(sm, dict):
            continue
        mode = sm.get("alphaMode")
        if isinstance(mode, str) and mode != "OPAQUE" and m.get("alphaMode") != mode:
            m["alphaMode"] = mode
            changed = True
        cut = sm.get("alphaCutoff")
        if isinstance(cut, (int, float)) and m.get("alphaCutoff") != cut:
            if mode in ("MASK", "BLEND") or sm.get("alphaMode") == "MASK":
                m["alphaCutoff"] = cut
                changed = True
        elif mode == "MASK" and not isinstance(m.get("alphaCutoff"), (int, float)):
            m["alphaCutoff"] = 0.5
            changed = True
        if sm.get("doubleSided") is True and m.get("doubleSided") is not True:
            m["doubleSided"] = True
            changed = True
    if changed:
        out.write_text(json.dumps(odoc, separators=(",", ":")), encoding="utf-8")


def lite(slug, ratio, target_tris=0):
    import subprocess
    base = ROOT / "models" / slug
    out = base / f"{slug}_lite.gltf"
    if out.exists():
        return
    src = base / f"{slug}_1k.gltf"
    if not src.is_file():
        raise PinError("missing file %s (needed by the lite step)" % src)
    if target_tris > 0:
        tris = gltf_triangles(src)
        if tris > 0:
            ratio = min(1.0, max(0.001, float(target_tris) / float(tris)))
    subprocess.run(["gltfpack", "-i", str(src), "-o", str(out), "-si", str(ratio),
                    "-noq", "-tr", "-kn", "-km"], check=True, stdout=subprocess.DEVNULL)
    keep_leaf_alpha(src, out)
    print("   lite", slug, round(ratio, 4))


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
        files, decals, budget = load_pins()
        check_expected(files, decals)
        pinned = pinned_bytes(files, decals)
        if pinned > budget:
            raise PinError("pinned downloads total %.1f MB, over the %.0f MB budget"
                           % (pinned / 1e6, budget / 1e6))
        print("pinned files: %d decals: %d (%.1f MB)" % (len(files), len(decals), pinned / 1e6))
        for rel in sorted(files):
            download(rel, files[rel])
        fetch_decals(decals)
    except PinError as exc:
        print("error: %s" % exc, file=sys.stderr)
        return 1
    try:
        for s in TERRAIN:
            print("pack", s)
            pack_terrain(s)
        trim_sheet()
        for s, r in LITE.items():
            lite(s, r, LITE_TRI_TARGET.get(s, 0))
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
