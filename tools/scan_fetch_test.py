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


def main():
    tests = [test_real_pins, test_host_validation, test_extract_and_skip, test_mismatch_and_bad_zip,
             test_member_rules, test_pack_names_missing_file, test_lite_names_missing_file,
             test_gltf_triangles, test_keep_leaf_alpha]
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
