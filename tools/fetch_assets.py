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
Conifer saplings (fir_sapling, fir_sapling_medium, pine_sapling_small) keep their
needle/twig primitives out of gltfpack: foliage components are thinned in Python and
scaled about their centroids to keep >= 60% of the source leaf area, while only the
trunk/branches are simplified. Stale _lite files (no/older version marker) are rebuilt.
Needs Pillow for the packing step (pip install pillow) and gltfpack (npm i -g gltfpack).
"""
import array
import base64
import copy
import hashlib
import json
import math
import re
import struct
import subprocess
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
# Sapling scans have hundreds of thousands of triangles; gltfpack -si stripped their
# needle cards completely. These three conifers get the Python foliage-preserving lite
# build instead (see build_foliage_lite): each variant stays under this many triangles.
LITE_TRI_TARGET = {"fir_sapling": 12000, "fir_sapling_medium": 12000, "pine_sapling_small": 12000}
FOLIAGE_MODELS = ("fir_sapling", "fir_sapling_medium", "pine_sapling_small")
LITE_VARIANT_MAX_TRIS = 25000
LITE_VARIANT_TRI_BUDGET = 24000  # target, leaves margin below the hard 25k check
WOOD_VARIANT_TRI_TARGET = 3000  # trunk/branches triangle target per variant
FOLIAGE_KEEP_FRACTION = 0.5  # even deterministic cap on the kept component fraction
FOLIAGE_AREA_TARGET = 0.62  # scale kept components up to this leaf area share
FOLIAGE_MIN_AREA_RATIO = 0.60  # hard check: lite leaf area >= 60% of source
FOLIAGE_LITE_VERSION = 1
FOLIAGE_LITE_KEY = "foliage_lite_version"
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


_COMPONENT_FORMAT = {5120: "b", 5121: "B", 5122: "h", 5123: "H", 5125: "I", 5126: "f"}
_COMPONENT_SIZE = {"b": 1, "B": 1, "h": 2, "H": 2, "I": 4, "f": 4}
_ACCESSOR_COMPS = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}
_ATTR_ORDER = ("POSITION", "NORMAL", "TEXCOORD_0")
_ATTR_COMPS = {"POSITION": 3, "NORMAL": 3, "TEXCOORD_0": 2}


def load_gltf(path: Path):
    """Read a .gltf document and its buffers (external files or data URIs)."""
    try:
        doc = json.loads(path.read_text(encoding="utf-8"))
    except Exception as exc:  # noqa: BLE001
        raise PinError("cannot read glTF %s: %s" % (path, exc))
    if not isinstance(doc, dict):
        raise PinError("bad glTF %s" % path)
    buffers = []
    for entry in doc.get("buffers") or []:
        if not isinstance(entry, dict):
            raise PinError("bad buffer entry in %s" % path)
        uri = entry.get("uri")
        if isinstance(uri, str) and uri.startswith("data:"):
            try:
                head, payload = uri.split(",", 1)
                if ";base64" in head:
                    data = base64.b64decode(payload)
                else:
                    data = urllib.parse.unquote_to_bytes(payload)
            except Exception as exc:  # noqa: BLE001
                raise PinError("bad data URI buffer in %s: %s" % (path, exc))
            buffers.append(data)
        elif isinstance(uri, str) and uri:
            bufp = path.parent / urllib.parse.unquote(uri)
            if not bufp.is_file():
                raise PinError("missing file %s (buffer of %s)" % (bufp, path))
            buffers.append(bufp.read_bytes())
        else:
            raise PinError("glTF buffer without uri in %s" % path)
    return doc, buffers


def _read_accessor(doc, buffers, accessor_index):
    accessors = doc.get("accessors") or []
    views = doc.get("bufferViews") or []
    if not isinstance(accessor_index, int) or accessor_index < 0 or accessor_index >= len(accessors):
        raise PinError("bad accessor index %r" % (accessor_index,))
    acc = accessors[accessor_index]
    if not isinstance(acc, dict):
        raise PinError("bad accessor %d" % accessor_index)
    ct = acc.get("componentType")
    if ct not in _COMPONENT_FORMAT:
        raise PinError("unsupported accessor componentType %r" % (ct,))
    typ = acc.get("type")
    if typ not in _ACCESSOR_COMPS:
        raise PinError("unsupported accessor type %r" % (typ,))
    comps = _ACCESSOR_COMPS[typ]
    fmt = _COMPONENT_FORMAT[ct]
    elem = _COMPONENT_SIZE[fmt]
    count = acc.get("count")
    if not isinstance(count, int) or count < 0:
        raise PinError("bad accessor count %r" % (count,))
    bvi = acc.get("bufferView")
    if not isinstance(bvi, int) or bvi < 0 or bvi >= len(views):
        raise PinError("accessor without bufferView is not supported")
    bv = views[bvi]
    if not isinstance(bv, dict):
        raise PinError("bad bufferView %d" % bvi)
    buf_index = bv.get("buffer", 0)
    if not isinstance(buf_index, int) or buf_index < 0 or buf_index >= len(buffers):
        raise PinError("bad buffer index %r" % (buf_index,))
    buf = buffers[buf_index]
    base = int(bv.get("byteOffset", 0)) + int(acc.get("byteOffset", 0))
    stride = bv.get("byteStride")
    if stride is None:
        stride = elem * comps
    if not isinstance(stride, int) or stride < elem * comps:
        raise PinError("bad byteStride %r" % (stride,))
    if acc.get("normalized"):
        raise PinError("normalized accessors are not supported")
    need = base + (count - 1) * stride + elem * comps if count > 0 else base
    if base < 0 or need > len(buf):
        raise PinError("accessor %d reads past its buffer" % accessor_index)
    if stride == elem * comps:
        arr = array.array(fmt)
        if arr.itemsize != elem:
            raise PinError("unsupported platform: array item size %d != %d" % (arr.itemsize, elem))
        arr.frombytes(buf[base:base + count * stride])
        if sys.byteorder != "little" and elem > 1:
            arr.byteswap()
        vals = list(arr)
    else:
        vals = []
        code = "<" + fmt * comps
        for i in range(count):
            vals.extend(struct.unpack_from(code, buf, base + i * stride))
    if comps == 1:
        return vals
    return [tuple(vals[i * comps:(i + 1) * comps]) for i in range(count)]


def read_primitive(doc, buffers, prim):
    """Decode a TRIANGLES primitive into {'attributes': {name: [tuple]}, 'indices': [int], 'material'}."""
    if not isinstance(prim, dict):
        raise PinError("bad primitive")
    mode = prim.get("mode", 4)
    if mode != 4:
        raise PinError("unsupported primitive mode %r (triangles only)" % (mode,))
    attrs = prim.get("attributes")
    if not isinstance(attrs, dict) or "POSITION" not in attrs:
        raise PinError("primitive without POSITION")
    unsupported = sorted(set(attrs) - set(_ATTR_ORDER))
    if unsupported:
        raise PinError("unsupported primitive attributes: %s" % ", ".join(unsupported))
    out_attrs = {}
    for key in _ATTR_ORDER:
        if key in attrs:
            vals = _read_accessor(doc, buffers, attrs[key])
            if not vals or not isinstance(vals[0], tuple) or len(vals[0]) != _ATTR_COMPS[key]:
                raise PinError("attribute %s has wrong component count" % key)
            out_attrs[key] = vals
    nverts = len(out_attrs["POSITION"])
    for key in ("NORMAL", "TEXCOORD_0"):
        if key in out_attrs and len(out_attrs[key]) != nverts:
            raise PinError("attribute %s count differs from POSITION" % key)
    idx_ref = prim.get("indices")
    if idx_ref is None:
        indices = list(range(nverts))
    else:
        accessors = doc.get("accessors") or []
        acc = accessors[idx_ref] if isinstance(idx_ref, int) and 0 <= idx_ref < len(accessors) else None
        if not isinstance(acc, dict) or acc.get("componentType") not in (5121, 5123, 5125):
            raise PinError("indices must be an unsigned integer accessor")
        if acc.get("type") != "SCALAR":
            raise PinError("indices accessor must be SCALAR")
        indices = [int(v) for v in _read_accessor(doc, buffers, idx_ref)]
    if len(indices) % 3 != 0:
        raise PinError("index count %d is not a multiple of 3" % len(indices))
    for v in indices:
        if v < 0 or v >= nverts:
            raise PinError("index %d out of range (%d vertices)" % (v, nverts))
    return {"attributes": out_attrs, "indices": indices, "material": prim.get("material")}


def tri_count(prim) -> int:
    return len(prim["indices"]) // 3


def _tri_area(a, b, c) -> float:
    ux = b[0] - a[0]
    uy = b[1] - a[1]
    uz = b[2] - a[2]
    vx = c[0] - a[0]
    vy = c[1] - a[1]
    vz = c[2] - a[2]
    cx = uy * vz - uz * vy
    cy = uz * vx - ux * vz
    cz = ux * vy - uy * vx
    return 0.5 * math.sqrt(cx * cx + cy * cy + cz * cz)


def primitive_area(prim) -> float:
    pos = prim["attributes"]["POSITION"]
    idx = prim["indices"]
    total = 0.0
    for t in range(0, len(idx), 3):
        total += _tri_area(pos[idx[t]], pos[idx[t + 1]], pos[idx[t + 2]])
    return total


def connected_components(num_verts: int, indices):
    """Split triangles into connected components (via shared vertex indices); returns tri-id lists."""
    if not indices:
        return []
    parent = list(range(num_verts))
    size = [1] * num_verts

    def find(x):
        while parent[x] != x:
            parent[x] = parent[parent[x]]
            x = parent[x]
        return x

    def union(x, y):
        rx = find(x)
        ry = find(y)
        if rx == ry:
            return
        if size[rx] < size[ry]:
            rx, ry = ry, rx
        parent[ry] = rx
        size[rx] += size[ry]

    for t in range(0, len(indices), 3):
        a = indices[t]
        union(a, indices[t + 1])
        union(a, indices[t + 2])
    groups = {}
    for t in range(0, len(indices), 3):
        root = find(indices[t])
        groups.setdefault(root, []).append(t // 3)
    return sorted(groups.values(), key=lambda c: c[0])


def material_is_foliage(materials, index) -> bool:
    """Needle/twig/leaf materials: twig/needle/leaf in the name, or alpha MASK/BLEND."""
    if not isinstance(index, int) or index < 0 or index >= len(materials):
        return False
    m = materials[index]
    if not isinstance(m, dict):
        return False
    name = str(m.get("name", "")).lower()
    for word in ("twig", "needle", "leaf", "leaves", "foliage"):
        if word in name:
            return True
    mode = m.get("alphaMode")
    return isinstance(mode, str) and mode.upper() in ("MASK", "BLEND")


def _even_indices(n: int, k: int):
    if k >= n:
        return list(range(n))
    return [((2 * i + 1) * n) // (2 * k) for i in range(k)]


def thin_foliage(prim, tri_budget: int):
    """Thin a foliage primitive: keep an even deterministic fraction of connected components
    and scale each kept component about its centroid so total leaf area >= 60% of source."""
    pos = prim["attributes"]["POSITION"]
    idx = prim["indices"]
    total_tris = len(idx) // 3
    if total_tris == 0:
        raise PinError("foliage primitive has no triangles")
    components = connected_components(len(pos), idx)
    items = []
    source_area = 0.0
    for tri_ids in components:
        used = set()
        area = 0.0
        for t in tri_ids:
            base = 3 * t
            a = idx[base]
            b = idx[base + 1]
            c = idx[base + 2]
            used.add(a)
            used.add(b)
            used.add(c)
            area += _tri_area(pos[a], pos[b], pos[c])
        n = len(used)
        sx = sy = sz = 0.0
        for v in used:
            p = pos[v]
            sx += p[0]
            sy += p[1]
            sz += p[2]
        items.append({"tri_ids": tri_ids, "tris": len(tri_ids), "area": area,
                      "centroid": (sx / n, sy / n, sz / n)})
        source_area += area
    if source_area <= 0.0:
        raise PinError("foliage primitive has zero surface area")
    items.sort(key=lambda it: (round(it["centroid"][1], 5), round(it["centroid"][0], 5),
                               round(it["centroid"][2], 5), it["tri_ids"][0]))
    n = len(items)
    frac = 1.0
    if tri_budget < total_tris:
        frac = min(FOLIAGE_KEEP_FRACTION, float(tri_budget) / float(total_tris))
    n_keep = max(1, min(n, int(n * frac)))
    while n_keep > 1:
        ids = _even_indices(n, n_keep)
        sel_tris = sum(items[j]["tris"] for j in ids)
        if sel_tris <= tri_budget:
            break
        n_keep = max(1, min(n_keep - 1, int(n_keep * float(tri_budget) / float(sel_tris))))
    ids = _even_indices(n, n_keep)
    sel_tris = sum(items[j]["tris"] for j in ids)
    if sel_tris > tri_budget:
        raise PinError("foliage component needs %d triangles, over its budget %d" % (sel_tris, tri_budget))
    kept_area_raw = sum(items[j]["area"] for j in ids)
    if kept_area_raw <= 0.0:
        raise PinError("kept foliage components have zero area")
    target_area = FOLIAGE_AREA_TARGET * source_area
    scale = 1.0
    if kept_area_raw < target_area:
        scale = math.sqrt(target_area / kept_area_raw)
    src_attrs = prim["attributes"]
    dst = {key: [] for key in _ATTR_ORDER if key in src_attrs}
    new_idx = []
    for j in ids:
        item = items[j]
        tri_ids = item["tri_ids"]
        used = set()
        for t in tri_ids:
            base = 3 * t
            used.add(idx[base])
            used.add(idx[base + 1])
            used.add(idx[base + 2])
        cx, cy, cz = item["centroid"]
        local = {}
        for v in sorted(used):
            p = pos[v]
            local[v] = len(dst["POSITION"])
            dst["POSITION"].append((cx + (p[0] - cx) * scale, cy + (p[1] - cy) * scale,
                                    cz + (p[2] - cz) * scale))
            if "NORMAL" in dst:
                dst["NORMAL"].append(src_attrs["NORMAL"][v])
            if "TEXCOORD_0" in dst:
                dst["TEXCOORD_0"].append(src_attrs["TEXCOORD_0"][v])
        for t in tri_ids:
            base = 3 * t
            new_idx.append(local[idx[base]])
            new_idx.append(local[idx[base + 1]])
            new_idx.append(local[idx[base + 2]])
    return {"attributes": dst, "indices": new_idx, "material": prim.get("material")}


def _to_bytes(fmt: str, values) -> bytes:
    arr = array.array(fmt, values)
    if sys.byteorder != "little" and arr.itemsize > 1:
        arr.byteswap()
    return arr.tobytes()


def _attr_bytes(values) -> bytes:
    flat = []
    for v in values:
        flat.extend(v)
    return _to_bytes("f", flat)


def _pack_prims(prims_per_mesh):
    data = bytearray()
    views = []
    accessors = []

    def add_view(payload: bytes, target: int) -> int:
        while len(data) % 4:
            data.append(0)
        offset = len(data)
        data.extend(payload)
        views.append({"buffer": 0, "byteOffset": offset, "byteLength": len(payload), "target": target})
        return len(views) - 1

    meshes_json = []
    for prims in prims_per_mesh:
        pjs = []
        for prim in prims:
            attrs = {}
            for key in _ATTR_ORDER:
                vals = prim["attributes"].get(key)
                if not vals:
                    continue
                vi = add_view(_attr_bytes(vals), 34962)
                acc = {"bufferView": vi, "componentType": 5126, "count": len(vals),
                       "type": "VEC3" if _ATTR_COMPS[key] == 3 else "VEC2"}
                if key == "POSITION":
                    acc["min"] = [min(v[0] for v in vals), min(v[1] for v in vals), min(v[2] for v in vals)]
                    acc["max"] = [max(v[0] for v in vals), max(v[1] for v in vals), max(v[2] for v in vals)]
                attrs[key] = len(accessors)
                accessors.append(acc)
            idx = prim["indices"]
            if len(idx) % 3 != 0:
                raise PinError("cannot pack indices: %d is not a multiple of 3" % len(idx))
            vi = add_view(_to_bytes("I", idx), 34963)
            pj = {"attributes": attrs, "indices": len(accessors), "mode": 4}
            accessors.append({"bufferView": vi, "componentType": 5125, "count": len(idx), "type": "SCALAR"})
            if prim.get("material") is not None:
                pj["material"] = prim["material"]
            pjs.append(pj)
        meshes_json.append(pjs)
    return bytes(data), accessors, views, meshes_json


def _write_wood_gltf(path: Path, prim, material_index=0) -> None:
    temp_prim = {"attributes": prim["attributes"], "indices": prim["indices"], "material": material_index}
    data, accessors, views, meshes_json = _pack_prims([[temp_prim]])
    doc = {
        "asset": {"version": "2.0"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"mesh": 0}],
        "meshes": [{"primitives": meshes_json[0]}],
        "materials": [{"name": "wood"}],
        "accessors": accessors,
        "bufferViews": views,
        "buffers": [{"uri": path.with_suffix(".bin").name, "byteLength": len(data)}],
    }
    path.write_text(json.dumps(doc, separators=(",", ":")), encoding="utf-8")
    path.with_suffix(".bin").write_bytes(data)


def _simplify_primitive_with_gltfpack(prim, ratio: float):
    """Simplify one wood (trunk/branches) primitive with gltfpack -si; foliage never goes here."""
    if not (0.0 < ratio < 1.0):
        return prim
    with tempfile.TemporaryDirectory(prefix="lf_wood_") as d:
        tmp = Path(d)
        in_path = tmp / "wood_in.gltf"
        out_path = tmp / "wood_out.gltf"
        _write_wood_gltf(in_path, prim)
        subprocess.run(["gltfpack", "-i", str(in_path), "-o", str(out_path), "-si", str(ratio),
                        "-noq", "-tr", "-kn", "-km"], check=True, stdout=subprocess.DEVNULL)
        odoc, obufs = load_gltf(out_path)
        omeshes = odoc.get("meshes") or []
        if len(omeshes) != 1:
            raise PinError("gltfpack wood output has %d meshes" % len(omeshes))
        oprims = omeshes[0].get("primitives") or []
        if len(oprims) != 1:
            raise PinError("gltfpack wood output has %d primitives" % len(oprims))
        res = read_primitive(odoc, obufs, oprims[0])
        res["material"] = prim.get("material")
        if tri_count(res) == 0:
            raise PinError("gltfpack removed all wood triangles")
        return res


def _lite_version(path: Path):
    try:
        doc = json.loads(path.read_text(encoding="utf-8"))
    except Exception:  # noqa: BLE001
        return None
    if not isinstance(doc, dict):
        return None
    asset = doc.get("asset")
    if not isinstance(asset, dict):
        return None
    extras = asset.get("extras")
    if not isinstance(extras, dict):
        return None
    return extras.get(FOLIAGE_LITE_KEY)


def _variants_below_ratio(area: float, source: float) -> bool:
    return area < FOLIAGE_MIN_AREA_RATIO * source - 1e-9 * max(source, 1.0)


def check_foliage_lite(src: Path, out: Path):
    """Fail loudly unless the lite file has foliage primitives with >= 60% source leaf area
    and every variant is within LITE_VARIANT_MAX_TRIS triangles. Returns stats."""
    sdoc, sbufs = load_gltf(src)
    odoc, obufs = load_gltf(out)
    smats = sdoc.get("materials") or []
    omats = odoc.get("materials") or []
    smeshes = sdoc.get("meshes") or []
    omeshes = odoc.get("meshes") or []
    if len(omeshes) != len(smeshes):
        raise PinError("foliage lite check %s: %d meshes, source has %d"
                       % (out.name, len(omeshes), len(smeshes)))
    total_src = 0.0
    total_lite = 0.0
    foliage_prims = 0
    max_tris = 0
    for mi, smesh in enumerate(smeshes):
        s_area = 0.0
        s_has = False
        for prim in smesh.get("primitives") or []:
            pdata = read_primitive(sdoc, sbufs, prim)
            if material_is_foliage(smats, pdata.get("material")):
                s_has = True
                s_area += primitive_area(pdata)
        if s_has and s_area <= 0.0:
            raise PinError("foliage lite check %s: source variant %d foliage has zero area" % (out.name, mi))
        omesh = omeshes[mi]
        if not isinstance(omesh, dict):
            raise PinError("foliage lite check %s: bad mesh %d" % (out.name, mi))
        o_area = 0.0
        o_prims = 0
        o_tris = 0
        for prim in omesh.get("primitives") or []:
            pdata = read_primitive(odoc, obufs, prim)
            o_tris += tri_count(pdata)
            if material_is_foliage(omats, pdata.get("material")):
                o_prims += 1
                o_area += primitive_area(pdata)
        if o_tris > LITE_VARIANT_MAX_TRIS:
            raise PinError("foliage lite check %s: variant %d has %d triangles (max %d)"
                           % (out.name, mi, o_tris, LITE_VARIANT_MAX_TRIS))
        max_tris = max(max_tris, o_tris)
        if s_has and o_prims == 0:
            raise PinError("foliage lite check %s: variant %d has no foliage primitive" % (out.name, mi))
        if s_has and _variants_below_ratio(o_area, s_area):
            raise PinError("foliage lite check %s: variant %d leaf area %.6g is %.1f%% of source %.6g (need >= %.0f%%)"
                           % (out.name, mi, o_area, 100.0 * o_area / s_area, s_area,
                              100.0 * FOLIAGE_MIN_AREA_RATIO))
        if s_has:
            total_src += s_area
            total_lite += o_area
        foliage_prims += o_prims
    if total_src <= 0.0:
        raise PinError("foliage lite check %s: source has no foliage surface area" % src.name)
    if foliage_prims == 0:
        raise PinError("foliage lite check %s: no foliage primitive present" % out.name)
    if _variants_below_ratio(total_lite, total_src):
        raise PinError("foliage lite check %s: leaf area %.6g is %.1f%% of source %.6g (need >= %.0f%%)"
                       % (out.name, total_lite, 100.0 * total_lite / total_src, total_src,
                          100.0 * FOLIAGE_MIN_AREA_RATIO))
    return {"foliage_prims": foliage_prims, "source_area": total_src, "lite_area": total_lite,
            "area_ratio": total_lite / total_src, "max_variant_tris": max_tris}


def _build_foliage_lite(slug, src, out):
    doc, buffers = load_gltf(src)
    materials = doc.get("materials") or []
    meshes = doc.get("meshes") or []
    if not meshes:
        raise PinError("no meshes in %s" % src)
    prims_per_mesh = []
    for mi, smesh in enumerate(meshes):
        src_prims = []
        for prim in smesh.get("primitives") or []:
            pdata = read_primitive(doc, buffers, prim)
            src_prims.append((material_is_foliage(materials, pdata.get("material")), pdata))
        wood_tris = sum(tri_count(p) for isf, p in src_prims if not isf)
        wood_ratio = 1.0
        if wood_tris > WOOD_VARIANT_TRI_TARGET and wood_tris > 0:
            wood_ratio = max(0.001, float(WOOD_VARIANT_TRI_TARGET) / float(wood_tris))
        out_prims = [None] * len(src_prims)
        wood_actual = 0
        for i, (isf, p) in enumerate(src_prims):
            if isf:
                continue
            if wood_ratio < 1.0:
                w = _simplify_primitive_with_gltfpack(p, wood_ratio)
            else:
                w = p
            out_prims[i] = w
            wood_actual += tri_count(w)
        foliage_budget = LITE_VARIANT_TRI_BUDGET - wood_actual
        if foliage_budget < 1:
            raise PinError("variant %d of %s has %d wood triangles, no budget left for foliage"
                           % (mi, slug, wood_actual))
        foliage_indices = [i for i, (isf, _) in enumerate(src_prims) if isf]
        allocated = 0
        for pos_i, i in enumerate(foliage_indices):
            p = src_prims[i][1]
            remaining_budget = foliage_budget - allocated
            if remaining_budget < 1:
                raise PinError("variant %d of %s ran out of foliage triangle budget" % (mi, slug))
            if pos_i == len(foliage_indices) - 1:
                b = remaining_budget
            else:
                remaining_tris = sum(tri_count(src_prims[j][1]) for j in foliage_indices[pos_i:])
                slots = len(foliage_indices) - pos_i - 1
                share = int(remaining_budget * float(tri_count(p)) / float(remaining_tris))
                b = max(1, min(share, remaining_budget - slots))
            thinned = thin_foliage(p, b)
            allocated += tri_count(thinned)
            out_prims[i] = thinned
        total = sum(tri_count(p) for p in out_prims)
        if total > LITE_VARIANT_MAX_TRIS:
            raise PinError("variant %d of %s has %d triangles, over the %d limit"
                           % (mi, slug, total, LITE_VARIANT_MAX_TRIS))
        prims_per_mesh.append(out_prims)
    bin_data, accessors, views, meshes_json = _pack_prims(prims_per_mesh)
    out_meshes_json = []
    for smesh, pjs in zip(meshes, meshes_json):
        entry = {k: copy.deepcopy(v) for k, v in smesh.items() if k != "primitives"}
        entry["primitives"] = pjs
        out_meshes_json.append(entry)
    src_asset = doc.get("asset") if isinstance(doc.get("asset"), dict) else {}
    asset = copy.deepcopy(src_asset)
    asset["version"] = "2.0"
    asset["generator"] = "fetch_assets foliage trim (gltfpack wood)"
    extras = asset.get("extras") if isinstance(asset.get("extras"), dict) else {}
    extras = dict(extras)
    extras[FOLIAGE_LITE_KEY] = FOLIAGE_LITE_VERSION
    asset["extras"] = extras
    out_doc = {"asset": asset}
    for key in ("extensionsUsed", "extensionsRequired"):
        if key in doc:
            out_doc[key] = copy.deepcopy(doc[key])
    out_doc["scene"] = doc.get("scene", 0)
    for key in ("scenes", "nodes", "materials", "textures", "images", "samplers"):
        if key in doc:
            out_doc[key] = copy.deepcopy(doc[key])
    out_doc["meshes"] = out_meshes_json
    out_doc["accessors"] = accessors
    out_doc["bufferViews"] = views
    bin_name = f"{slug}_lite.bin"
    out_doc["buffers"] = [{"uri": bin_name, "byteLength": len(bin_data)}]
    with tempfile.TemporaryDirectory(prefix="lf_out_") as d:
        tdir = Path(d)
        t_gltf = tdir / out.name
        t_bin = tdir / bin_name
        t_bin.write_bytes(bin_data)
        t_gltf.write_text(json.dumps(out_doc, separators=(",", ":")), encoding="utf-8")
        stats = check_foliage_lite(src, t_gltf)
        t_bin.replace(out.with_name(bin_name))
        t_gltf.replace(out)
    return stats


def lite(slug, ratio, target_tris=0):
    base = ROOT / "models" / slug
    out = base / f"{slug}_lite.gltf"
    if slug in FOLIAGE_MODELS:
        src = base / f"{slug}_1k.gltf"
        if not src.is_file():
            raise PinError("missing file %s (needed by the lite step)" % src)
        if out.exists() and _lite_version(out) == FOLIAGE_LITE_VERSION:
            check_foliage_lite(src, out)
            return
        if out.exists():
            print("   rebuild stale foliage lite", slug)
        stats = _build_foliage_lite(slug, src, out)
        print("   lite", slug, "foliage %.0f%% area, max %d tris/variant"
              % (100.0 * stats["area_ratio"], stats["max_variant_tris"]))
        return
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
