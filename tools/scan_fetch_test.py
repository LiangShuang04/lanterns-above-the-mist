#!/usr/bin/env python3
"""Offline self-test for the ambientCG decal pins in tools/fetch_assets.py.

Builds made-up decal zips in a temp dir, serves them from a temp file (no network),
and checks extraction, hashing, pin validation, budget accounting and skipping.
Plain asserts; exit 0 on success, 1 on failure.
Usage: python3 tools/scan_fetch_test.py
"""
import copy
import hashlib
import json
import struct
import sys
import tempfile
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import fetch_assets as fa  # noqa: E402

PIN_FILE = HERE / "cc0_pins.json"
EXPECTED = {
    "Leaking012A_1K-PNG": (5116195, "253c6a68df80d2c794819d2d6312a0cbac6f73def3768415b38c8c11f10c149e"),
    "Leaking016A_1K-PNG": (2658269, "73598944cff981a5de03157a76d6f63682afd7f4c75a4f6cb4dd55ddc7ee8efd"),
    "Leaking019C_1K-PNG": (6806587, "cb0d69c138e6642a187891ffc85d710fd9b70d8fdb24162d70e6a985043e17e6"),
}


def reset():
    fa.PINS = PIN_FILE
    fa.ROOT = Path(tempfile.mkdtemp(prefix="ms_fetch"))

    def no_network(url):
        raise AssertionError("network access in self-test: %s" % url)
    fa.get = no_network


def make_zip(path: Path, members: dict) -> bytes:
    path.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(path, "w", zipfile.ZIP_STORED) as zf:
        for name, data in members.items():
            zf.writestr(name, data)
    return path.read_bytes()


def write_pins(path: Path, doc: dict) -> None:
    path.write_text(json.dumps(doc), encoding="utf-8")


def real_doc() -> dict:
    return json.loads(PIN_FILE.read_text(encoding="utf-8"))


def expect_pin_error(doc: dict, label: str) -> None:
    with tempfile.TemporaryDirectory() as d:
        p = Path(d) / "pins.json"
        write_pins(p, doc)
        fa.PINS = p
        raised = False
        try:
            fa.load_pins()
        except fa.PinError:
            raised = True
        assert raised, "load_pins should reject %s" % label


def test_real_pins():
    reset()
    files, decals, budget = fa.load_pins()
    assert budget == 1024 * 1024 * 1024, budget
    assert len(files) > 100, "existing Poly Haven pins kept (%d)" % len(files)
    assert "hdri/wasteland_clouds_puresky_2k.hdr" in files
    assert set(decals) == set(EXPECTED), sorted(decals)
    for name, (size, sha) in EXPECTED.items():
        e = decals[name]
        assert e["size"] == size, (name, e["size"])
        assert e["sha256"] == sha, (name, e["sha256"])
        assert e["url"] == "https://ambientcg.com/get?file=%s.zip" % name, e["url"]
        assert fa.decal_id(name) == name.split("_1K")[0]
    assert "models/fir_sapling/fir_sapling.bin" in files
    assert "models/fir_sapling/fir_sapling_1k.gltf" in files
    assert "models/fir_sapling_medium/fir_sapling_medium.bin" in files
    assert "models/fir_sapling_medium/fir_sapling_medium_1k.gltf" in files
    for slug in ("fir_sapling", "fir_sapling_medium", "pine_sapling_small"):
        assert slug in fa.MODELS, "conifer model %s missing from MODELS" % slug
        assert slug in fa.LITE, "conifer model %s has no lite step" % slug
        assert slug in fa.FOLIAGE_MODELS, "conifer model %s missing from FOLIAGE_MODELS" % slug
    assert fa.LITE_VARIANT_MAX_TRIS == 25000
    assert fa.FOLIAGE_MIN_AREA_RATIO >= 0.60
    fa.check_expected(files, decals)
    assert fa.pinned_bytes(files, decals) == (
        sum(e["size"] for e in files.values()) + sum(e["size"] for e in decals.values())), "decal zips count in budget"
    print("ok real pins")


def test_host_validation():
    reset()
    bad_urls = [
        "https://evilambientcg.com/get?file=Leaking012A_1K-PNG.zip",
        "https://ambientcg.com.evil.com/get?file=Leaking012A_1K-PNG.zip",
        "https://ambientcg.com@evil.com/get?file=Leaking012A_1K-PNG.zip",
        "http://ambientcg.com/get?file=Leaking012A_1K-PNG.zip",
        "https://ambientcg.com:8443/get?file=Leaking012A_1K-PNG.zip",
        "https://dl.ambientcg.com/get?file=Leaking012A_1K-PNG.zip",
        "https://ambientcg.com/get?file=Other_1K-PNG.zip",
        "https://ambientcg.com/other?file=Leaking012A_1K-PNG.zip",
    ]
    for url in bad_urls:
        doc = real_doc()
        doc["decals"]["Leaking012A_1K-PNG"]["url"] = url
        expect_pin_error(doc, url)
    for key, val in (("sha256", "abc"), ("sha256", "Z" * 64), ("size", 0), ("size", -1), ("size", "5")):
        doc = real_doc()
        doc["decals"]["Leaking012A_1K-PNG"][key] = val
        expect_pin_error(doc, "%s=%r" % (key, val))
    doc = real_doc()
    doc["decals"]["../evil_1K-PNG"] = copy.deepcopy(doc["decals"]["Leaking012A_1K-PNG"])
    expect_pin_error(doc, "unsafe decal name")
    doc = real_doc()
    del doc["decals"]["Leaking019C_1K-PNG"]
    with tempfile.TemporaryDirectory() as d:
        p = Path(d) / "pins.json"
        write_pins(p, doc)
        fa.PINS = p
        files, decals, _ = fa.load_pins()
        raised = False
        try:
            fa.check_expected(files, decals)
        except fa.PinError:
            raised = True
        assert raised, "missing decal pin must fail check_expected"
    print("ok host/pin validation")


def decal_fixture(tmp: Path, name="Leaking012A_1K-PNG", members=None):
    if members is None:
        members = {
            name + "_Color.png": b"COLOR-" + name.encode(),
            name + "_NormalGL.png": b"NORMAL-" + name.encode(),
            "README.txt": b"ignore me",
            "sub/" + name + "_Color.png": b"not exact",
            name + "_Roughness.png": b"not wanted",
        }
    zpath = tmp / (name + ".zip")
    data = make_zip(zpath, members)
    entry = {
        "url": "https://ambientcg.com/get?file=%s.zip" % name,
        "size": len(data),
        "sha256": hashlib.sha256(data).hexdigest(),
    }
    return zpath, data, entry


def serve(path: Path, calls: list):
    def get(url):
        calls.append(url)
        return path.read_bytes()
    return get


def test_extract_and_skip():
    reset()
    name = "Leaking012A_1K-PNG"
    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d)
        zpath, data, entry = decal_fixture(tmp)
        calls = []
        fa.get = serve(zpath, calls)
        got = fa.fetch_decals({name: entry})
        assert got == len(data), got
        assert calls == [entry["url"]], calls
        out = fa.ROOT / "decals" / "Leaking012A"
        assert (out / (name + "_Color.png")).read_bytes() == b"COLOR-" + name.encode(), "color member extracted"
        assert (out / (name + "_NormalGL.png")).read_bytes() == b"NORMAL-" + name.encode(), "normal member extracted"
        extracted = sorted(p.relative_to(fa.ROOT).as_posix() for p in fa.ROOT.rglob("*") if p.is_file())
        assert extracted == [
            "decals/Leaking012A/%s_Color.png" % name,
            "decals/Leaking012A/%s_NormalGL.png" % name,
        ], extracted
        calls.clear()
        assert fa.fetch_decals({name: entry}) == 0, "already present skips"
        assert calls == [], "skip makes no download"
    print("ok extract and skip")


def test_mismatch_and_bad_zip():
    reset()
    name = "Leaking016A_1K-PNG"
    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d)
        zpath, data, entry = decal_fixture(tmp, name)
        bad = dict(entry, sha256="0" * 64)
        fa.get = serve(zpath, [])
        raised = False
        try:
            fa.download_decal(name, bad)
        except fa.PinError:
            raised = True
        assert raised, "sha256 mismatch must fail"
        assert not (fa.ROOT / "decals").exists(), "mismatch writes nothing"
        bad = dict(entry, size=entry["size"] + 1)
        raised = False
        try:
            fa.download_decal(name, bad)
        except fa.PinError:
            raised = True
        assert raised, "size mismatch must fail"
        assert not (fa.ROOT / "decals").exists(), "size mismatch writes nothing"
        trash = tmp / "trash.zip"
        trash.write_bytes(b"this is not a zip file")
        bad = {"url": "https://ambientcg.com/get?file=%s.zip" % name,
               "size": trash.stat().st_size,
               "sha256": hashlib.sha256(trash.read_bytes()).hexdigest()}
        fa.get = serve(trash, [])
        raised = False
        try:
            fa.download_decal(name, bad)
        except fa.PinError:
            raised = True
        assert raised, "bad zip must fail"
        assert not (fa.ROOT / "decals").exists(), "bad zip writes nothing"
    print("ok mismatch and bad zip")


def test_member_rules():
    reset()
    name = "Leaking019C_1K-PNG"
    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d)
        variants = [
            {name + "_Color.png": b"c", "README.txt": b"x"},
            {"sub/" + name + "_Color.png": b"c", "sub/" + name + "_NormalGL.png": b"n"},
            {name + "_Color.png": b"c", "extra/" + name + "_NormalGL.png": b"n"},
        ]
        for members in variants:
            zpath, data, entry = decal_fixture(tmp, name, members)
            fa.get = serve(zpath, [])
            raised = False
            try:
                fa.download_decal(name, entry)
            except fa.PinError:
                raised = True
            assert raised, "member rules must fail for %s" % sorted(members)
            assert not (fa.ROOT / "decals").exists(), "failed zip writes nothing"
    print("ok member rules")


def test_pack_names_missing_file():
    """F10: a missing source in the pack step must name the file, not raise an
    empty StopIteration. The sky pin is kept untouched by this fix."""
    reset()
    from PIL import Image
    slug = "packtest"
    d = fa.ROOT / "textures" / slug
    d.mkdir(parents=True)
    for suffix, ext in (("diff", "jpg"), ("nor_gl", "jpg"), ("arm", "jpg")):
        Image.new("RGB", (4, 4), (10, 20, 30)).save(
            d / ("%s_%s_1k.%s" % (slug, suffix, ext)), format="JPEG")
    raised = False
    msg = ""
    try:
        fa.pack_terrain(slug)
    except fa.PinError as exc:
        raised = True
        msg = str(exc)
    assert raised, "missing disp must fail the pack step"
    assert "packtest_disp_1k.png" in msg, "error must name the missing file: %r" % msg
    assert not (d / (slug + "_alb_h.png")).exists(), "failed pack writes nothing"
    Image.new("L", (4, 4), 200).save(d / (slug + "_disp_1k.png"))
    fa.pack_terrain(slug)
    assert (d / (slug + "_alb_h.png")).is_file() and (d / (slug + "_nrm_r.png")).is_file()
    print("ok pack names missing file")


def test_lite_names_missing_file():
    reset()
    raised = False
    msg = ""
    try:
        fa.lite("nosuchmodel", 0.05)
    except fa.PinError as exc:
        raised = True
        msg = str(exc)
    assert raised, "missing model gltf must fail the lite step"
    assert "nosuchmodel_1k.gltf" in msg, "error must name the missing file: %r" % msg
    print("ok lite names missing file")


def test_gltf_triangles():
    reset()
    d = fa.ROOT / "models" / "tri_count"
    d.mkdir(parents=True)
    p = d / "tri_count_1k.gltf"
    p.write_text(json.dumps({
        "meshes": [{"primitives": [{"indices": 0}, {"indices": 1}, {"attributes": {"POSITION": 2}}]}],
        "accessors": [{"count": 30}, {"count": 12}, {"count": 9}],
    }), encoding="utf-8")
    assert fa.gltf_triangles(p) == 17, fa.gltf_triangles(p)
    p.write_text("not json", encoding="utf-8")
    assert fa.gltf_triangles(p) == 0
    print("ok gltf triangles")


def test_keep_leaf_alpha():
    reset()
    d = fa.ROOT / "models" / "alpha_test"
    d.mkdir(parents=True)
    src = d / "alpha_test_1k.gltf"
    out = d / "alpha_test_lite.gltf"
    src.write_text(json.dumps({"materials": [
        {"name": "bark"},
        {"name": "leaf", "alphaMode": "MASK", "alphaCutoff": 0.5, "doubleSided": True},
    ]}), encoding="utf-8")
    out.write_text(json.dumps({"materials": [
        {"name": "bark", "doubleSided": True},
        {"name": "leaf", "doubleSided": True},
    ]}), encoding="utf-8")
    fa.keep_leaf_alpha(src, out)
    mats = json.loads(out.read_text(encoding="utf-8"))["materials"]
    assert "alphaMode" not in mats[0], mats[0]
    assert mats[1].get("alphaMode") == "MASK" and mats[1].get("alphaCutoff") == 0.5, mats[1]
    print("ok keep leaf alpha")


def quad_prim(count: int, material: int, size: float = 1.0) -> dict:
    """A synthetic foliage/wood primitive made of `count` separate quads (2 triangles each)."""
    pos = []
    nor = []
    uvs = []
    idx = []
    h = size / 2.0
    for k in range(count):
        cx = 2.0 * k
        cy = float(k)
        cz = 0.0
        base = len(pos)
        pos.extend([(cx - h, cy, cz - h), (cx + h, cy, cz - h),
                    (cx + h, cy, cz + h), (cx - h, cy, cz + h)])
        nor.extend([(0.0, 1.0, 0.0)] * 4)
        uvs.extend([(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)])
        idx.extend([base, base + 1, base + 2, base, base + 2, base + 3])
    return {"POSITION": pos, "NORMAL": nor, "TEXCOORD_0": uvs, "indices": idx, "material": material}


def write_mesh_gltf(path: Path, meshes: list, materials: list) -> None:
    """Write a small self-contained .gltf + .bin fixture (independent of fetch_assets' writer)."""
    buf = bytearray()
    views = []
    accessors = []

    def add(data: bytes, target: int) -> int:
        while len(buf) % 4:
            buf.append(0)
        off = len(buf)
        buf.extend(data)
        views.append({"buffer": 0, "byteOffset": off, "byteLength": len(data), "target": target})
        return len(views) - 1

    mjson = []
    for mesh in meshes:
        pjs = []
        for prim in mesh["primitives"]:
            attrs = {}
            for key, typ, comps in (("POSITION", "VEC3", 3), ("NORMAL", "VEC3", 3), ("TEXCOORD_0", "VEC2", 2)):
                if key not in prim:
                    continue
                vals = prim[key]
                flat = [c for v in vals for c in v]
                vi = add(struct.pack("<%df" % len(flat), *flat), 34962)
                acc = {"bufferView": vi, "componentType": 5126, "count": len(vals), "type": typ}
                if key == "POSITION":
                    acc["min"] = [min(v[i] for v in vals) for i in range(3)]
                    acc["max"] = [max(v[i] for v in vals) for i in range(3)]
                attrs[key] = len(accessors)
                accessors.append(acc)
            idx = prim["indices"]
            vi = add(struct.pack("<%dI" % len(idx), *idx), 34963)
            accessors.append({"bufferView": vi, "componentType": 5125, "count": len(idx), "type": "SCALAR"})
            pj = {"attributes": attrs, "indices": len(accessors) - 1, "mode": 4}
            if prim.get("material") is not None:
                pj["material"] = prim["material"]
            pjs.append(pj)
        mjson.append({"name": mesh.get("name", ""), "primitives": pjs})
    doc = {
        "asset": {"version": "2.0"},
        "scene": 0,
        "scenes": [{"nodes": list(range(len(mjson)))}],
        "nodes": [{"mesh": i} for i in range(len(mjson))],
        "meshes": mjson,
        "materials": materials,
        "accessors": accessors,
        "bufferViews": views,
        "buffers": [{"uri": path.with_suffix(".bin").name, "byteLength": len(buf)}],
    }
    path.write_text(json.dumps(doc), encoding="utf-8")
    path.with_suffix(".bin").write_bytes(bytes(buf))


def make_conifer_source(slug: str = "fir_sapling", variants: int = 2) -> Path:
    d = fa.ROOT / "models" / slug
    d.mkdir(parents=True, exist_ok=True)
    mats = [
        {"name": slug + "_bark", "doubleSided": True},
        {"name": slug + "_twigs", "alphaMode": "MASK", "alphaCutoff": 0.5, "doubleSided": True},
        {"name": slug + "_branches_dead"},
    ]
    meshes = []
    for i in range(variants):
        wood = quad_prim(1, 0, size=0.5)
        fol = quad_prim(4, 1, size=1.0)
        dead = quad_prim(1, 2, size=0.25)
        meshes.append({"name": "%s_%d" % (slug, i), "primitives": [wood, fol, dead]})
    src = d / ("%s_1k.gltf" % slug)
    write_mesh_gltf(src, meshes, mats)
    return src


def test_connected_components_and_thinning():
    reset()
    flat = quad_prim(4, 1, size=1.0)
    prim = {"attributes": {"POSITION": flat["POSITION"], "NORMAL": flat["NORMAL"],
                           "TEXCOORD_0": flat["TEXCOORD_0"]},
            "indices": flat["indices"], "material": flat["material"]}
    comps = fa.connected_components(len(prim["attributes"]["POSITION"]), prim["indices"])
    assert len(comps) == 4, comps
    assert [len(c) for c in comps] == [2, 2, 2, 2], comps
    assert fa.tri_count(prim) == 8
    src_area = fa.primitive_area(prim)
    assert abs(src_area - 4.0) < 1e-6, src_area
    out1 = fa.thin_foliage(prim, 4)
    out2 = fa.thin_foliage(prim, 4)
    assert out1 == out2, "thinning must be deterministic"
    assert fa.tri_count(out1) == 4, fa.tri_count(out1)
    area = fa.primitive_area(out1)
    assert area >= fa.FOLIAGE_MIN_AREA_RATIO * src_area - 1e-9, (area, src_area)
    comps_out = fa.connected_components(len(out1["attributes"]["POSITION"]), out1["indices"])
    assert len(comps_out) == 2, comps_out
    src_centroids = []
    for tri_ids in comps:
        used = set()
        for t in tri_ids:
            for k in range(3):
                used.add(prim["indices"][3 * t + k])
        pts = [prim["attributes"]["POSITION"][v] for v in used]
        src_centroids.append((sum(p[0] for p in pts) / 4.0, sum(p[1] for p in pts) / 4.0,
                              sum(p[2] for p in pts) / 4.0))
    out_centroids = []
    for tri_ids in comps_out:
        used = set()
        for t in tri_ids:
            for k in range(3):
                used.add(out1["indices"][3 * t + k])
        pts = [out1["attributes"]["POSITION"][v] for v in used]
        out_centroids.append((sum(p[0] for p in pts) / 4.0, sum(p[1] for p in pts) / 4.0,
                              sum(p[2] for p in pts) / 4.0))
    for c in out_centroids:
        assert any(abs(c[0] - s[0]) < 1e-5 and abs(c[1] - s[1]) < 1e-5 and abs(c[2] - s[2]) < 1e-5
                   for s in src_centroids), c
    full = fa.thin_foliage(prim, 8)
    assert fa.tri_count(full) == 8
    assert abs(fa.primitive_area(full) - src_area) < 1e-5
    print("ok foliage components and thinning")


def test_conifer_lite_pipeline_and_check():
    reset()
    src = make_conifer_source()
    orig_simplify = fa._simplify_primitive_with_gltfpack
    orig_wood_target = fa.WOOD_VARIANT_TRI_TARGET
    calls = []

    def fake_simplify(prim, ratio):
        calls.append((prim.get("material"), ratio, fa.tri_count(prim)))
        return {"attributes": prim["attributes"], "indices": prim["indices"][:3],
                "material": prim.get("material")}

    fa._simplify_primitive_with_gltfpack = fake_simplify
    fa.WOOD_VARIANT_TRI_TARGET = 1
    try:
        fa.lite("fir_sapling", 0.025, 0)
        out = fa.ROOT / "models" / "fir_sapling" / "fir_sapling_lite.gltf"
        assert out.is_file(), "lite gltf written"
        assert out.with_name("fir_sapling_lite.bin").is_file()
        doc = json.loads(out.read_text(encoding="utf-8"))
        assert doc["asset"]["extras"][fa.FOLIAGE_LITE_KEY] == fa.FOLIAGE_LITE_VERSION
        assert calls and all(c[0] in (0, 2) for c in calls), calls
        assert doc["materials"][1]["alphaMode"] == "MASK"
        assert doc["materials"][1]["alphaCutoff"] == 0.5
        odoc, obufs = fa.load_gltf(out)
        foliage_seen = 0
        for mesh in odoc["meshes"]:
            for prim in mesh["primitives"]:
                pdata = fa.read_primitive(odoc, obufs, prim)
                if fa.material_is_foliage(odoc["materials"], pdata.get("material")):
                    foliage_seen += 1
                    assert fa.tri_count(pdata) == 8
                    assert abs(fa.primitive_area(pdata) - 4.0) < 1e-5
        assert foliage_seen == 2, foliage_seen
        stats = fa.check_foliage_lite(src, out)
        assert stats["foliage_prims"] == 2, stats
        assert stats["area_ratio"] >= fa.FOLIAGE_MIN_AREA_RATIO, stats
        calls.clear()

        def should_not_simplify(prim, ratio):
            raise AssertionError("current lite file was rebuilt")

        fa._simplify_primitive_with_gltfpack = should_not_simplify
        fa.lite("fir_sapling", 0.025, 0)
        assert calls == [], calls
        doc["asset"]["extras"][fa.FOLIAGE_LITE_KEY] = fa.FOLIAGE_LITE_VERSION - 1
        out.write_text(json.dumps(doc), encoding="utf-8")
        fa._simplify_primitive_with_gltfpack = fake_simplify
        fa.lite("fir_sapling", 0.025, 0)
        assert calls and all(c[0] in (0, 2) for c in calls), calls
        doc2 = json.loads(out.read_text(encoding="utf-8"))
        assert doc2["asset"]["extras"][fa.FOLIAGE_LITE_KEY] == fa.FOLIAGE_LITE_VERSION
        out.write_text(json.dumps({"asset": {"version": "2.0", "generator": "gltfpack 1.3"}}),
                       encoding="utf-8")
        calls.clear()
        fa.lite("fir_sapling", 0.025, 0)
        assert calls, "old lite without version marker must be rebuilt"
        assert fa.check_foliage_lite(src, out)["area_ratio"] >= fa.FOLIAGE_MIN_AREA_RATIO
    finally:
        fa._simplify_primitive_with_gltfpack = orig_simplify
        fa.WOOD_VARIANT_TRI_TARGET = orig_wood_target
    print("ok conifer lite pipeline")


def test_check_foliage_lite_failures():
    reset()
    src = make_conifer_source(variants=1)
    d = fa.ROOT / "models" / "fir_sapling"
    mats = json.loads(src.read_text(encoding="utf-8"))["materials"]
    wood = quad_prim(1, 0, size=0.5)
    fol = quad_prim(4, 1, size=1.0)

    def expect_fail(meshes, needle):
        bad = d / "fir_sapling_bad.gltf"
        write_mesh_gltf(bad, meshes, mats)
        raised = False
        msg = ""
        try:
            fa.check_foliage_lite(src, bad)
        except fa.PinError as exc:
            raised = True
            msg = str(exc)
        assert raised, "check must fail for %s" % needle
        assert needle in msg.lower(), msg

    expect_fail([{"name": "a", "primitives": [wood]}], "no foliage primitive")
    expect_fail([{"name": "a", "primitives": [wood, quad_prim(1, 1, size=1.0)]}], "leaf area")
    many = quad_prim(4, 1, size=1.0)
    many["indices"] = [0, 1, 2] * 25001
    expect_fail([{"name": "a", "primitives": [wood, many]}], "triangles")
    ok_bad = d / "fir_sapling_ok.gltf"
    write_mesh_gltf(ok_bad, [{"name": "a", "primitives": [wood, fol]}], mats)
    stats = fa.check_foliage_lite(src, ok_bad)
    assert stats["foliage_prims"] == 1 and stats["area_ratio"] >= 0.99, stats
    print("ok foliage lite check failures")


def main():
    tests = [test_real_pins, test_host_validation, test_extract_and_skip, test_mismatch_and_bad_zip,
             test_member_rules, test_pack_names_missing_file, test_lite_names_missing_file,
             test_gltf_triangles, test_keep_leaf_alpha, test_connected_components_and_thinning,
             test_conifer_lite_pipeline_and_check, test_check_foliage_lite_failures]
    failures = 0
    for t in tests:
        try:
            t()
        except Exception as exc:  # noqa: BLE001
            failures += 1
            print("FAIL %s: %s" % (t.__name__, exc), file=sys.stderr)
    print("Result: %d failure(s)" % failures)
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
