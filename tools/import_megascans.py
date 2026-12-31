#!/usr/bin/env python3
"""Import Fab/Megascans downloads (texture sets, terrain scans, glTF models) into assets/megascans/.

Usage:
  python3 tools/import_megascans.py [drop_dir=~/Megascans] [--out assets/megascans]
                                    [--library data/scan_library.json]

The drop directory is only read, never modified. Megascans assets are licensed
(Fab Standard License) and must never be committed (assets/megascans is gitignored).
"""
import argparse
import base64
import io
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path
from urllib.parse import unquote

try:
    from PIL import Image
except Exception:
    Image = None

MAX_TEX = 2048
MAX_SOURCE_BYTES = 500 * 1024 * 1024
MAX_ASSET_BYTES = 100 * 1024 * 1024
MAX_TOTAL_BYTES = int(1.5 * 1024 * 1024 * 1024)
NO_LOD_SIMPLIFY = 0.25
# F6 policy: lod0 = the highest-detail LOD whose triangle count (read from glTF
# accessor metadata) is <= this budget; lod1 = the next coarser one. 100k triangles
# per prop is the ceiling for a third-person browser game with many props on screen
# at once; raw scans are far denser than one prop needs (the LITE ratios in
# fetch_assets.py simplify scans by 70-96 %), so the budget stops an unnecessary
# 500k-triangle lod0 from being imported. A LOD whose triangle count cannot be read
# never fits the budget; if no LOD fits, the coarsest is kept (closest to budget).
LOD0_TRI_BUDGET = 100_000
# F8: one zip may not expand beyond this; checked before extraction (zip-bomb guard).
MAX_UNCOMPRESSED_BYTES = 1024 * 1024 * 1024
IMG_EXT = {".png", ".jpg", ".jpeg", ".tga", ".bmp", ".webp", ".tif", ".tiff"}
PRIORITY_RANK = {"A": 0, "B": 1, "C": 2}
GENERIC_TITLE_WORDS = {"3d", "the", "and", "of", "a", "an", "set", "pack", "scan", "model", "texture"}


class BrokenError(Exception):
    pass


def _resample():
    r = getattr(Image, "Resampling", None)
    return r.LANCZOS if r is not None else Image.LANCZOS


def _nearest_pow2(n, cap=MAX_TEX):
    n = max(1, min(int(n), cap))
    lo = 1
    while lo * 2 <= n:
        lo *= 2
    hi = min(lo * 2, cap)
    return hi if (n - lo) > (hi - n) else lo


def _fit_size(size):
    w, h = size
    if w <= 0 or h <= 0:
        return (1, 1)
    scale = min(1.0, float(MAX_TEX) / float(max(w, h)))
    nw = max(1, int(round(w * scale)))
    nh = max(1, int(round(h * scale)))
    return (_nearest_pow2(nw), _nearest_pow2(nh))


def resize_img(img, size=None):
    target = size if size is not None else _fit_size(img.size)
    if img.size == target:
        return img
    return img.resize(target, _resample())


def resize_to(img, size):
    if img.size == size:
        return img
    return img.resize(size, _resample())


def load_image_bytes(data, label):
    if Image is None:
        raise RuntimeError("Pillow (PIL) is required: pip install pillow")
    try:
        im = Image.open(io.BytesIO(data))
        im.load()
        return im
    except Exception as exc:
        raise BrokenError("corrupt image %s: %s" % (label, exc))


def load_image(path, mode="RGB"):
    if Image is None:
        raise RuntimeError("Pillow (PIL) is required: pip install pillow")
    try:
        with Image.open(path) as im:
            im.load()
            return im.convert(mode)
    except Exception as exc:
        raise BrokenError("corrupt image %s: %s" % (path.name, exc))


def save_png(img, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    img.save(path, format="PNG")


def classify_image(stem):
    s = stem.lower()
    c = re.sub(r"[^a-z0-9]+", "", s)
    toks = set(t for t in re.split(r"[^a-z0-9]+", s) if t)
    if "opacity" in c or "opacity" in toks or "alpha" in toks:
        return "opacity"
    if "displacement" in c or toks & {"disp", "height", "hgt"}:
        return "height"
    if "normal" in c or toks & {"nor", "nrm", "norm"}:
        return "normal"
    if "orm" in toks or "occlusionroughnessmetallic" in c:
        return "orm"
    if "ambientocclusion" in c or toks & {"ao", "occlusion"}:
        return "ao"
    if "roughness" in c or toks & {"rough", "rgh"}:
        return "roughness"
    if "basecolor" in c or "albedo" in c or "diffuse" in c or "diff" in toks:
        return "albedo"
    return None


def is_dx_name(stem):
    s = stem.lower()
    c = re.sub(r"[^a-z0-9]+", "", s)
    toks = set(t for t in re.split(r"[^a-z0-9]+", s) if t)
    if "directx" in c or "normaldx" in c:
        return True
    return bool(toks & {"dx"})


def rel_files(root):
    out = []
    root = Path(root)
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames.sort()
        for fn in sorted(filenames):
            if fn == ".DS_Store" or fn.startswith("._"):
                continue
            p = Path(dirpath) / fn
            try:
                out.append((p, p.relative_to(root).as_posix()))
            except ValueError:
                continue
    return out


def scan_units(drop_dir):
    units = []
    for entry in sorted(drop_dir.iterdir(), key=lambda p: p.name.lower()):
        name = entry.name
        if name.startswith(".") or name == "__MACOSX":
            continue
        if entry.is_dir():
            entries = rel_files(entry)
            size = 0
            for p, _ in entries:
                try:
                    size += p.stat().st_size
                except OSError:
                    pass
            units.append({"name": name, "path": entry, "kind": "dir",
                          "files": [rel for _, rel in entries], "size": size})
        elif entry.is_file() and entry.suffix.lower() == ".zip":
            try:
                with zipfile.ZipFile(entry) as zf:
                    names = zf.namelist()
            except Exception as exc:
                units.append({"name": name, "path": entry, "kind": "zip", "files": [],
                              "size": entry.stat().st_size, "error": "corrupt zip: %s" % exc})
                continue
            files = []
            for raw in names:
                nm = raw.replace("\\", "/")
                if nm.endswith("/"):
                    continue
                parts = nm.split("/")
                if "__MACOSX" in parts:
                    continue
                base = parts[-1]
                if base == ".DS_Store" or base.startswith("._"):
                    continue
                files.append(nm)
            units.append({"name": name, "path": entry, "kind": "zip",
                          "files": files, "size": entry.stat().st_size})
    return units


def _camel_norm(s):
    s = re.sub(r"([a-z0-9])([A-Z])", r"\1_\2", s)
    s = re.sub(r"([A-Z]+)([A-Z][a-z])", r"\1_\2", s)
    return re.sub(r"[^a-z0-9]+", "_", s.lower()).strip("_")


def _haystack(unit):
    parts = [Path(unit["name"]).stem] + [Path(rel).stem for rel in unit["files"]]
    text = " ".join(parts)
    text = re.sub(r"([a-z0-9])([A-Z])", r"\1 \2", text)
    text = re.sub(r"([A-Z]+)([A-Z][a-z])", r"\1 \2", text)
    tokens = set(t for t in re.split(r"[^a-z0-9]+", text.lower()) if t)
    compact = re.sub(r"[^a-z0-9]+", "", text.lower())
    return compact, tokens


def _need_name_matches(unit, need_id):
    nid = _camel_norm(need_id)
    uname = _camel_norm(Path(unit["name"]).stem)
    if not nid:
        return False
    return (uname == nid or uname.startswith(nid + "_") or uname.endswith("_" + nid)
            or ("_" + nid + "_") in uname)


def _need_word_matches(need, compact, tokens):
    for raw in need.get("match") or []:
        cw = re.sub(r"[^a-z0-9]+", "", str(raw).lower())
        if not cw:
            continue
        if cw in compact:
            return True
        wt = [t for t in re.split(r"[^a-z0-9]+", str(raw).lower()) if t]
        if wt and all(t in tokens for t in wt):
            return True
    title = need.get("title") or ""
    if title:
        tt = [t for t in re.findall(r"[a-z0-9]+", title.lower())
              if len(t) >= 2 and t not in GENERIC_TITLE_WORDS]
        if tt:
            title_compact = "".join(tt)
            if title_compact and title_compact in compact:
                return True
            if all(t in tokens for t in tt):
                return True
    return False


def assign_units(units, needs):
    matched = {}
    unknown = []
    per_need = {}
    for unit in units:
        compact, tokens = _haystack(unit)
        strong = [nid for nid in needs if _need_name_matches(unit, nid)]
        if len(strong) == 1:
            per_need.setdefault(strong[0], []).append((unit, True))
        elif len(strong) > 1:
            unknown.append((unit["name"], "ambiguous: name matches several needs: " + ", ".join(sorted(strong))))
        else:
            weak = [nid for nid in needs
                    if isinstance(needs[nid], dict) and _need_word_matches(needs[nid], compact, tokens)]
            if len(weak) == 1:
                per_need.setdefault(weak[0], []).append((unit, False))
            elif len(weak) > 1:
                unknown.append((unit["name"], "ambiguous: matches several needs: " + ", ".join(sorted(weak))))
            else:
                unknown.append((unit["name"], "no matching need"))
    for nid, cands in per_need.items():
        if len(cands) == 1:
            matched[nid] = cands[0][0]
            continue
        strong = [u for u, s in cands if s]
        if len(strong) == 1:
            matched[nid] = strong[0]
            for u, s in cands:
                if u is not strong[0]:
                    unknown.append((u["name"], "ambiguous: extra download for need %s" % nid))
        else:
            for u, s in cands:
                unknown.append((u["name"], "ambiguous: several downloads for need %s" % nid))
    return matched, unknown


def _cap_mb(n):
    return "%d MB" % (n // (1024 * 1024))


def extract_zip(zip_path, dest):
    try:
        with zipfile.ZipFile(zip_path) as zf:
            declared = sum(i.file_size for i in zf.infolist() if not i.is_dir())
            if declared > MAX_UNCOMPRESSED_BYTES:
                raise BrokenError("zip %s expands to %.0f MB, over the %s cap (not extracted)"
                                  % (zip_path.name, declared / 1e6, _cap_mb(MAX_UNCOMPRESSED_BYTES)))
            total = 0
            for info in zf.infolist():
                raw = info.filename
                nm = raw.replace("\\", "/")
                parts = [p for p in nm.split("/") if p not in ("", ".")]
                if not parts:
                    continue
                if "__MACOSX" in parts:
                    continue
                if parts[-1] == ".DS_Store" or parts[-1].startswith("._"):
                    continue
                if nm.startswith("/") or re.match(r"^[A-Za-z]:", nm):
                    raise BrokenError("unsafe zip path: %s" % raw)
                if any(p == ".." for p in parts):
                    raise BrokenError("unsafe zip path: %s" % raw)
                mode = (info.external_attr >> 16) & 0o170000
                if mode == 0o120000:
                    raise BrokenError("unsafe zip symlink: %s" % raw)
                target = dest.joinpath(*parts)
                try:
                    target.resolve().relative_to(dest.resolve())
                except ValueError:
                    raise BrokenError("unsafe zip path: %s" % raw)
                if info.is_dir() or raw.endswith("/"):
                    target.mkdir(parents=True, exist_ok=True)
                    continue
                target.parent.mkdir(parents=True, exist_ok=True)
                with zf.open(info) as src, open(target, "wb") as dst:
                    while True:
                        block = src.read(1 << 20)
                        if not block:
                            break
                        total += len(block)
                        if total > MAX_UNCOMPRESSED_BYTES:
                            raise BrokenError("zip %s expands beyond the %s cap (extraction stopped)"
                                              % (zip_path.name, _cap_mb(MAX_UNCOMPRESSED_BYTES)))
                        dst.write(block)
    except BrokenError:
        raise
    except Exception as exc:
        raise BrokenError("corrupt zip: %s" % exc)


def _pick_texture(kind_lists, kind):
    cands = kind_lists.get(kind, [])
    if not cands:
        return None

    def key(p):
        m = re.search(r"(?:^|[^a-z0-9])(\d+)k(?:[^a-z0-9]|$)", p.stem.lower())
        res = int(m.group(1)) * 1024 if m else 0
        return (res, p.stat().st_size, p.name.lower())

    return sorted(cands, key=key)[-1]


def import_textures(need_id, need, root, build_dir):
    kind = str(need.get("kind", "")).strip().lower()
    kind_lists = {}
    for p, rel in rel_files(root):
        if p.suffix.lower() not in IMG_EXT:
            continue
        k = classify_image(p.stem)
        if k:
            kind_lists.setdefault(k, []).append(p)
    alb_p = _pick_texture(kind_lists, "albedo")
    if alb_p is None:
        raise BrokenError("no albedo/basecolor texture found")
    alb = resize_img(load_image(alb_p, "RGB"))
    size = alb.size
    nrm_p = _pick_texture(kind_lists, "normal")
    if nrm_p is not None:
        nrm = resize_to(resize_img(load_image(nrm_p, "RGB")), size)
        if is_dx_name(nrm_p.stem):
            r, g, b = nrm.split()
            g = g.point(lambda v: 255 - v)
            nrm = Image.merge("RGB", (r, g, b))
    else:
        nrm = Image.new("RGB", size, (128, 128, 255))
    h_p = _pick_texture(kind_lists, "height")
    if h_p is not None:
        height = resize_to(resize_img(load_image(h_p, "L")), size)
    else:
        height = Image.new("L", size, 128)
    rough_p = _pick_texture(kind_lists, "roughness")
    orm_p = _pick_texture(kind_lists, "orm")
    ao_p = _pick_texture(kind_lists, "ao")
    op_p = _pick_texture(kind_lists, "opacity")
    orm_loaded = [None]

    def orm_parts():
        if orm_loaded[0] is None:
            if orm_p is None:
                orm_loaded[0] = (None, None)
            else:
                o = resize_to(resize_img(load_image(orm_p, "RGB")), size)
                r, g, b = o.split()
                orm_loaded[0] = (r, g)
        return orm_loaded[0]

    if rough_p is not None:
        rough = resize_to(resize_img(load_image(rough_p, "L")), size)
    else:
        _, og = orm_parts()
        rough = og if og is not None else Image.new("L", size, 128)
    if ao_p is not None:
        ao = resize_to(resize_img(load_image(ao_p, "L")), size)
    else:
        oa, _ = orm_parts()
        ao = oa
    opacity = None
    if op_p is not None:
        opacity = resize_to(resize_img(load_image(op_p, "L")), size)

    files = {}

    def save_rel(name, img):
        fn = "%s_%s.png" % (need_id, name)
        save_png(img, build_dir / fn)
        files[name] = "%s/%s" % (need_id, fn)

    if kind == "terrain":
        alb_h = Image.merge("RGBA", alb.split() + (height,))
        nrm_r = Image.merge("RGBA", nrm.split() + (rough,))
        save_rel("alb_h", alb_h)
        save_rel("nrm_r", nrm_r)
        save_rel("albedo", alb)
        save_rel("normal", nrm)
        save_rel("roughness", rough)
    else:
        save_rel("albedo", alb)
        save_rel("normal", nrm)
        save_rel("roughness", rough)
        if ao is not None:
            save_rel("ao", ao)
        if opacity is not None:
            save_rel("opacity", opacity)
    return files


def _sanitize_name(name):
    s = re.sub(r"[^A-Za-z0-9._-]+", "_", name)
    return s[:80] or "file"


def _check_glb_cap(src, size):
    if size > MAX_ASSET_BYTES:
        raise BrokenError("glb %s is %.0f MB, over the %s read cap (not read)"
                          % (src.name, size / 1e6, _cap_mb(MAX_ASSET_BYTES)))


def _unpack_glb(src):
    try:
        size = src.stat().st_size
    except OSError as exc:
        raise BrokenError("unreadable glb %s: %s" % (src.name, exc))
    _check_glb_cap(src, size)
    try:
        data = src.read_bytes()
    except Exception as exc:
        raise BrokenError("unreadable glb %s: %s" % (src.name, exc))
    if len(data) < 12 or data[:4] != b"glTF":
        raise BrokenError("corrupt glb: %s" % src.name)
    pos = 12
    json_chunk = None
    bin_chunk = b""
    while pos + 8 <= len(data):
        clen, ctype = struct.unpack_from("<II", data, pos)
        pos += 8
        if pos + clen > len(data):
            raise BrokenError("corrupt glb: %s (chunk runs past end of file)" % src.name)
        chunk = data[pos:pos + clen]
        pos += clen
        if ctype == 0x4E4F534A:
            json_chunk = chunk
        elif ctype == 0x004E4942:
            bin_chunk = chunk
    if json_chunk is None:
        raise BrokenError("corrupt glb: no JSON chunk in %s" % src.name)
    try:
        doc = json.loads(json_chunk.decode("utf-8"))
    except Exception as exc:
        raise BrokenError("corrupt glb JSON in %s: %s" % (src.name, exc))
    return doc, bin_chunk


def _gltf_doc(path):
    """Load only the JSON part of a glTF/GLB (never the binary chunk), for metadata."""
    if path.suffix.lower() == ".glb":
        try:
            size = path.stat().st_size
        except OSError as exc:
            raise BrokenError("unreadable glb %s: %s" % (path.name, exc))
        _check_glb_cap(path, size)
        with path.open("rb") as f:
            head = f.read(12)
            if len(head) < 12 or head[:4] != b"glTF":
                raise BrokenError("corrupt glb: %s" % path.name)
            pos = 12
            while pos + 8 <= size:
                f.seek(pos)
                hdr = f.read(8)
                if len(hdr) < 8:
                    break
                clen, ctype = struct.unpack("<II", hdr)
                if ctype == 0x4E4F534A:
                    return json.loads(f.read(clen).decode("utf-8"))
                pos += 8 + clen
        raise BrokenError("corrupt glb: no JSON chunk in %s" % path.name)
    return json.loads(path.read_text(encoding="utf-8"))


def _gltf_triangles(path):
    """Triangle count from glTF JSON metadata (accessor counts); None if unknown."""
    try:
        doc = _gltf_doc(path)
    except BrokenError:
        raise
    except Exception:
        return None
    if not isinstance(doc, dict):
        return None
    meshes = doc.get("meshes")
    accessors = doc.get("accessors")
    if not isinstance(meshes, list) or not isinstance(accessors, list):
        return None

    def acc_tris(idx):
        if not isinstance(idx, int) or not (0 <= idx < len(accessors)):
            return None
        acc = accessors[idx]
        if not isinstance(acc, dict) or not isinstance(acc.get("count"), int):
            return None
        return acc["count"] // 3

    total = 0
    for mesh in meshes:
        if not isinstance(mesh, dict):
            return None
        for prim in mesh.get("primitives", []) or []:
            if not isinstance(prim, dict):
                return None
            tris = acc_tris(prim.get("indices"))
            if tris is None:
                attrs = prim.get("attributes")
                tris = acc_tris(attrs.get("POSITION")) if isinstance(attrs, dict) else None
            if tris is None:
                return None
            total += tris
    return total


def _resolve_source(base_dir, uri, what):
    """Resolve a glTF buffer/image URI inside base_dir; reject absolute, "..", and
    symlinks that resolve outside base_dir."""
    rel = unquote(uri)
    norm = rel.replace("\\", "/")
    if re.match(r"^[A-Za-z]:", norm) or norm.startswith("/"):
        raise BrokenError("unsafe %s path %s" % (what, uri))
    if ".." in Path(norm).parts:
        raise BrokenError("unsafe %s path %s" % (what, uri))
    sfile = base_dir / norm
    try:
        base_r = base_dir.resolve()
        file_r = sfile.resolve()
        file_r.relative_to(base_r)
    except (ValueError, OSError):
        raise BrokenError("unsafe %s path %s" % (what, uri))
    if not file_r.is_file():
        raise BrokenError("missing %s %s" % (what, uri))
    return file_r


def _prepare_gltf(src, stage):
    stage.mkdir(parents=True, exist_ok=True)
    bin_chunk = None
    if src.suffix.lower() == ".glb":
        doc, bin_chunk = _unpack_glb(src)
        base_dir = None
    else:
        try:
            doc = json.loads(src.read_text(encoding="utf-8"))
        except Exception as exc:
            raise BrokenError("corrupt gltf %s: %s" % (src.name, exc))
        base_dir = src.parent
    if not isinstance(doc, dict):
        raise BrokenError("corrupt gltf %s: not an object" % src.name)
    for i, buf in enumerate(doc.get("buffers", []) or []):
        uri = buf.get("uri")
        if uri is None:
            if bin_chunk is not None:
                fn = "buf%d.bin" % i
                (stage / fn).write_bytes(bin_chunk)
                buf["uri"] = fn
            continue
        if uri.startswith("data:"):
            continue
        if base_dir is None:
            raise BrokenError("missing buffer %s" % uri)
        sfile = _resolve_source(base_dir, uri, "buffer")
        rel = unquote(uri)
        fn = "buf%d_%s" % (i, _sanitize_name(Path(rel).name))
        shutil.copy2(sfile, stage / fn)
        buf["uri"] = fn
    for i, img in enumerate(doc.get("images", []) or []):
        label = "image %d of %s" % (i, src.name)
        raw = None
        uri = img.get("uri")
        if uri is None and "bufferView" in img:
            bv_idx = img["bufferView"]
            views = doc.get("bufferViews", []) or []
            if not isinstance(bv_idx, int) or bv_idx < 0 or bv_idx >= len(views):
                raise BrokenError("bad image bufferView in %s" % src.name)
            if bin_chunk is None:
                raise BrokenError("embedded image without binary chunk in %s" % src.name)
            view = views[bv_idx]
            off = int(view.get("byteOffset", 0))
            ln = int(view.get("byteLength", 0))
            raw = bin_chunk[off:off + ln]
        elif uri is not None:
            if uri.startswith("data:"):
                try:
                    head, b64 = uri.split(",", 1)
                    raw = base64.b64decode(b64)
                except Exception as exc:
                    raise BrokenError("corrupt data URI image in %s: %s" % (src.name, exc))
            else:
                if base_dir is None:
                    raise BrokenError("missing texture %s" % uri)
                sfile = _resolve_source(base_dir, uri, "texture")
                try:
                    raw = sfile.read_bytes()
                except Exception as exc:
                    raise BrokenError("unreadable texture %s: %s" % (sfile.name, exc))
        else:
            continue
        im = load_image_bytes(raw, label)
        has_alpha = im.mode in ("RGBA", "LA", "PA") or ("transparency" in im.info)
        im = im.convert("RGBA" if has_alpha else "RGB")
        im = resize_img(im)
        fn = "tex%d.png" % i
        im.save(stage / fn, format="PNG")
        img.pop("bufferView", None)
        img.pop("mimeType", None)
        img["uri"] = fn
    out = stage / (_sanitize_name(src.stem) + ".gltf")
    out.write_text(json.dumps(doc, separators=(",", ":")), encoding="utf-8")
    return out


def _pick_lods(gltf_paths):
    """Pick the lod0/lod1 sources for one model download.

    F6: LOD numbers order detail (LOD0 most detailed). lod0 = the highest-detail
    LOD whose triangle count is <= LOD0_TRI_BUDGET; lod1 = the next coarser one.
    See the LOD0_TRI_BUDGET comment for the reasoning.
    """
    lods = {}
    for p in gltf_paths:
        m = re.search(r"lod(\d+)", p.stem, re.IGNORECASE)
        if m:
            n = int(m.group(1))
            if n not in lods or p.stat().st_size > lods[n].stat().st_size:
                lods[n] = p
    if lods:
        nums = sorted(lods)
        fits = []
        for n in nums:
            tri = _gltf_triangles(lods[n])
            if tri is not None and tri <= LOD0_TRI_BUDGET:
                fits.append(n)
        if fits:
            first = fits[0]
            picks = [(lods[first], False)]
            coarser = [n for n in nums if n > first]
            if coarser:
                picks.append((lods[coarser[0]], False))
        else:
            picks = [(lods[nums[-1]], False)]
        return picks
    cands = sorted(gltf_paths, key=lambda p: (-p.stat().st_size, str(p)))
    if len(cands) > 1:
        print("note: %d glTF files without LOD names, using %s" % (len(cands), cands[0].name))
    return [(cands[0], True)]


def _copy_gltf_refs(out_gltf, stage, build_dir):
    try:
        doc = json.loads(out_gltf.read_text(encoding="utf-8"))
    except Exception as exc:
        raise BrokenError("corrupt gltfpack output: %s" % exc)
    if not isinstance(doc, dict):
        raise BrokenError("corrupt gltfpack output")
    for arr in ("buffers", "images"):
        for item in doc.get(arr, []) or []:
            if not isinstance(item, dict):
                continue
            uri = item.get("uri")
            if not uri or uri.startswith("data:"):
                continue
            rel = unquote(uri)
            if re.match(r"^[A-Za-z]:", rel) or rel.startswith("/") or ".." in Path(rel).parts:
                raise BrokenError("unsafe resource path in gltfpack output: %s" % rel)
            dst = build_dir / rel
            if dst.exists():
                continue
            src = stage / rel
            if not src.is_file():
                raise BrokenError("gltfpack output references missing file %s" % rel)
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(src, dst)


def import_model(need_id, need, root, build_dir, work_dir):
    entries = rel_files(root)
    gltfs = [p for p, rel in entries if p.suffix.lower() in (".gltf", ".glb")]
    if not gltfs:
        fbx = [p for p, rel in entries if p.suffix.lower() == ".fbx"]
        if fbx:
            raise BrokenError("FBX only (no glTF); ask the user to re-export as glTF from Fab")
        raise BrokenError("no .gltf/.glb model found")
    picks = _pick_lods(gltfs)
    files = {}
    build_dir.mkdir(parents=True, exist_ok=True)
    for idx, (src, need_simplify) in enumerate(picks):
        key = "lod%d" % idx
        stage = work_dir / ("stage_%s_%d" % (need_id, idx))
        if stage.exists():
            shutil.rmtree(stage)
        staged_gltf = _prepare_gltf(src, stage)
        out_rel_name = key + ".gltf"
        out_gltf = build_dir / out_rel_name
        cmd = ["gltfpack", "-i", str(staged_gltf), "-o", str(out_gltf), "-noq", "-tr", "-kn", "-km"]
        if need_simplify:
            cmd += ["-si", str(NO_LOD_SIMPLIFY)]
        try:
            res = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                 universal_newlines=True)
        except FileNotFoundError:
            raise BrokenError("gltfpack CLI not found (install with npm i -g gltfpack)")
        if res.returncode != 0:
            lines = (res.stderr or res.stdout or "").strip().splitlines()
            msg = lines[-1] if lines else "exit %d" % res.returncode
            raise BrokenError("gltfpack failed: %s" % msg)
        if not out_gltf.is_file():
            raise BrokenError("gltfpack produced no output")
        _copy_gltf_refs(out_gltf, stage, build_dir)
        files[key] = "%s/%s" % (need_id, out_rel_name)
    return files


def import_one(need_id, need, unit, out_dir, work_dir):
    kind = str(need.get("kind", "")).strip().lower()
    build_dir = work_dir / ("build_" + need_id)
    if build_dir.exists():
        shutil.rmtree(build_dir)
    build_dir.mkdir(parents=True, exist_ok=True)
    if unit["kind"] == "zip":
        extract_root = work_dir / ("src_" + need_id)
        if extract_root.exists():
            shutil.rmtree(extract_root)
        extract_root.mkdir(parents=True, exist_ok=True)
        extract_zip(unit["path"], extract_root)
        root = extract_root
    else:
        root = unit["path"]
    if kind == "model":
        files = import_model(need_id, need, root, build_dir, work_dir)
    elif kind in ("terrain", "surface", "decal"):
        files = import_textures(need_id, need, root, build_dir)
    else:
        raise BrokenError("unknown kind %r in library" % kind)
    final_dir = out_dir / need_id
    if final_dir.exists():
        shutil.rmtree(final_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    shutil.move(str(build_dir), str(final_dir))
    return {"kind": kind, "size_m": need.get("size_m", 2.0), "files": files}


def existing_ok(entry, out_dir):
    if not isinstance(entry, dict):
        return False
    files = entry.get("files")
    if not isinstance(files, dict) or not files:
        return False
    for rel in files.values():
        if not isinstance(rel, str) or not rel:
            return False
        if not (out_dir / rel).is_file():
            return False
    return True


def dir_size(path):
    total = 0
    path = Path(path)
    if path.is_dir():
        for dirpath, dirnames, filenames in os.walk(path):
            for fn in filenames:
                try:
                    total += (Path(dirpath) / fn).stat().st_size
                except OSError:
                    pass
    elif path.is_file():
        try:
            total = path.stat().st_size
        except OSError:
            total = 0
    return total


def _valid_need_id(need_id):
    return bool(re.match(r"^[A-Za-z0-9][A-Za-z0-9._-]*$", need_id)) and ".." not in need_id


def main(argv=None):
    ap = argparse.ArgumentParser(description="Import Fab/Megascans downloads into assets/megascans/.")
    ap.add_argument("drop_dir", nargs="?", default=os.path.expanduser("~/Megascans"))
    ap.add_argument("--out", default="assets/megascans")
    ap.add_argument("--library", default="data/scan_library.json")
    args = ap.parse_args(argv)
    if Image is None:
        print("error: Pillow (PIL) is required: pip install pillow", file=sys.stderr)
        return 1
    lib_path = Path(args.library)
    try:
        lib = json.loads(lib_path.read_text(encoding="utf-8"))
    except Exception as exc:
        print("error: cannot read scan library %s: %s" % (lib_path, exc), file=sys.stderr)
        return 1
    needs = lib.get("needs") if isinstance(lib, dict) else None
    if not isinstance(needs, dict):
        print("error: scan library %s has no 'needs' object" % lib_path, file=sys.stderr)
        return 1
    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)
    manifest_path = out_dir / "manifest.json"
    manifest = {}
    if manifest_path.exists():
        try:
            loaded = json.loads(manifest_path.read_text(encoding="utf-8"))
        except Exception as exc:
            print("error: cannot read %s: %s" % (manifest_path, exc), file=sys.stderr)
            return 1
        if isinstance(loaded, dict):
            manifest = loaded
    drop_dir = Path(os.path.expanduser(str(args.drop_dir)))
    if not drop_dir.is_dir():
        print("note: drop directory not found: %s" % drop_dir)
        units = []
    else:
        units = scan_units(drop_dir)
    broken = []
    usable = []
    for unit in units:
        if unit.get("error"):
            broken.append((unit["name"], unit["error"]))
        else:
            usable.append(unit)
    matched, unknown = assign_units(usable, needs)
    imported = []
    oversized = []
    manifest_changed = False
    with tempfile.TemporaryDirectory(prefix="ms_import_") as td:
        work_root = Path(td)
        for need_id in sorted(needs):
            need = needs[need_id]
            if not isinstance(need, dict):
                broken.append((need_id, "library entry is not an object"))
                continue
            unit = matched.get(need_id)
            if unit is None:
                continue
            if not _valid_need_id(need_id):
                broken.append((unit["name"], "invalid need id %r" % need_id))
                continue
            if existing_ok(manifest.get(need_id), out_dir):
                imported.append((need_id, need.get("kind", ""), unit["name"], "already imported"))
                continue
            if unit["size"] > MAX_SOURCE_BYTES:
                oversized.append("%s source (%.0f MB, over the %s cap; skipped)"
                                 % (unit["name"], unit["size"] / 1e6, _cap_mb(MAX_SOURCE_BYTES)))
                continue
            try:
                entry = import_one(need_id, need, unit, out_dir, work_root / need_id)
            except BrokenError as exc:
                broken.append((unit["name"], "%s: %s" % (need_id, exc)))
                continue
            except Exception as exc:
                broken.append((unit["name"], "%s: unexpected error: %s" % (need_id, exc)))
                continue
            manifest[need_id] = entry
            manifest_changed = True
            imported.append((need_id, entry["kind"], unit["name"], ""))
    if manifest_changed:
        try:
            manifest_path.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n",
                                     encoding="utf-8")
        except Exception as exc:
            print("error: cannot write %s: %s" % (manifest_path, exc), file=sys.stderr)
            return 1
    for nid in sorted(matched):
        if manifest.get(nid) and (out_dir / nid).is_dir():
            sz = dir_size(out_dir / nid)
            if sz > MAX_ASSET_BYTES:
                oversized.append("%s output (%.0f MB)" % (nid, sz / 1e6))
    total_out = dir_size(out_dir)
    if total_out > MAX_TOTAL_BYTES:
        oversized.append("total output (%.0f MB)" % (total_out / 1e6))
    missing = [nid for nid in needs if nid not in matched]
    def _prio(nid):
        need = needs[nid]
        p = str(need.get("priority", "C")).upper() if isinstance(need, dict) else "C"
        return (PRIORITY_RANK.get(p, 9), nid)

    missing.sort(key=_prio)
    print("Megascans import report")
    print("Drop dir: %s" % drop_dir)
    print("Output:   %s" % out_dir)
    print("")
    print("Imported (%d):" % len(imported))
    for nid, kind, src, note in imported:
        print("  %s [%s] <- %s%s" % (nid, kind, src, (" (%s)" % note) if note else ""))
    print("Missing (%d):" % len(missing))
    for nid in missing:
        need = needs[nid] if isinstance(needs[nid], dict) else {}
        title = need.get("title") or ""
        url = need.get("url") or ""
        line = "  [%s] %s" % (need.get("priority", "?"), nid)
        if title:
            line += " %s" % title
        if url:
            line += " %s" % url
        print(line)
    print("Oversized (%d):" % len(oversized))
    for line in oversized:
        print("  " + line)
    print("Unknown (%d):" % len(unknown))
    for name, reason in unknown:
        print("  %s: %s" % (name, reason))
    print("Broken (%d):" % len(broken))
    for name, reason in broken:
        print("  %s: %s" % (name, reason))
    return 0


if __name__ == "__main__":
    sys.exit(main())
