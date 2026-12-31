#!/usr/bin/env python3
"""Self-test for tools/import_megascans.py using tiny made-up fixtures in a temp dir.

Never touches real scans or ~/Megascans. Plain asserts; exit 0 on success, 1 on failure.
Usage: python3 tools/scan_test_import.py
"""
import hashlib
import io
import json
import os
import struct
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

from PIL import Image

HERE = Path(__file__).resolve().parent
IMPORTER = HERE / "import_megascans.py"

FAKE_GLTFPACK = r'''
import json, os, sys
from pathlib import Path
args = sys.argv[1:]
inp = out = None
i = 0
while i < len(args):
    if args[i] == "-i":
        inp = args[i + 1]
        i += 2
    elif args[i] == "-o":
        out = args[i + 1]
        i += 2
    else:
        i += 1
log = os.environ.get("FAKE_GLTFPACK_LOG")
if log:
    with open(log, "a", encoding="utf-8") as fh:
        fh.write(json.dumps(args) + "\n")
if not inp or not out:
    sys.stderr.write("missing -i/-o\n")
    sys.exit(2)
Path(out).parent.mkdir(parents=True, exist_ok=True)
Path(out).write_bytes(Path(inp).read_bytes())
'''


def png_bytes(mode="RGB", size=(4, 4), color=(120, 80, 40)):
    buf = io.BytesIO()
    Image.new(mode, size, color).save(buf, format="PNG")
    return buf.getvalue()


def make_png(path, mode="RGB", size=(4, 4), color=(120, 80, 40)):
    path.parent.mkdir(parents=True, exist_ok=True)
    Image.new(mode, size, color).save(path, format="PNG")


def make_gltf(path, bin_name, images, tris=1):
    doc = {
        "asset": {"version": "2.0"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"mesh": 0}],
        "meshes": [{"primitives": [{"attributes": {"POSITION": 0}, "material": 0}]}],
        "materials": [{"pbrMetallicRoughness": {"baseColorTexture": {"index": 0}}}],
        "textures": [{"source": i} for i in range(len(images))],
        "images": [{"uri": name} for name in images],
        "buffers": [{"uri": bin_name, "byteLength": tris * 12}],
        "bufferViews": [{"buffer": 0, "byteOffset": 0, "byteLength": tris * 12}],
        "accessors": [{"bufferView": 0, "componentType": 5126, "count": tris,
                       "type": "VEC3", "min": [0, 0, 0], "max": [0, 0, 0]}],
    }
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(doc), encoding="utf-8")


def make_zip(path, members):
    path.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as zf:
        for name, data in members:
            zf.writestr(name, data)


def snapshot(root):
    items = {}
    for p in sorted(Path(root).rglob("*")):
        rel = p.relative_to(root).as_posix()
        if p.is_dir():
            items[rel] = ("dir",)
        else:
            data = p.read_bytes()
            st = p.stat()
            items[rel] = ("file", st.st_size, st.st_mtime_ns, hashlib.sha256(data).hexdigest())
    return items


def write_library(path):
    needs = {
        "sand_test": {"kind": "terrain", "replaces": "", "size_m": 2.0, "priority": "A",
                      "title": "", "url": "", "match": ["sandtest"]},
        "wall_test": {"kind": "surface", "replaces": "", "size_m": 1.0, "priority": "B",
                      "title": "", "url": "", "match": ["walltest"]},
        "statue_test": {"kind": "model", "replaces": "", "size_m": 2.0, "priority": "A",
                        "title": "Statue Test", "url": "", "match": ["statue"]},
        "shrine_test": {"kind": "model", "replaces": "", "size_m": 2.0, "priority": "B",
                        "title": "Shrine Test", "url": "", "match": ["shrine"]},
        "lodcap_test": {"kind": "model", "replaces": "", "size_m": 2.0, "priority": "B",
                        "title": "", "url": "", "match": ["lodcap"]},
        "fbx_test": {"kind": "model", "replaces": "", "size_m": 2.0, "priority": "C",
                     "title": "FBX Test", "url": "", "match": ["fbxtest"]},
        "broken_test": {"kind": "surface", "replaces": "", "size_m": 1.0, "priority": "C",
                        "title": "Broken Test", "url": "", "match": ["brokentest"]},
        "trap_test": {"kind": "surface", "replaces": "", "size_m": 1.0, "priority": "C",
                      "title": "Trap Test", "url": "", "match": ["traptest"]},
        "amb_a": {"kind": "surface", "replaces": "", "size_m": 1.0, "priority": "B",
                  "title": "", "url": "", "match": ["ambigword"]},
        "amb_b": {"kind": "surface", "replaces": "", "size_m": 1.0, "priority": "C",
                  "title": "", "url": "", "match": ["ambigword"]},
        "zeta_a": {"kind": "surface", "replaces": "", "size_m": 1.0, "priority": "A",
                   "title": "Zeta", "url": "https://example.invalid/zeta",
                   "match": ["notfoundanywhere"]},
        "evil_dotdot": {"kind": "model", "replaces": "", "size_m": 1.0, "priority": "C",
                        "title": "", "url": "", "match": ["evildotdot"]},
        "evil_abs": {"kind": "model", "replaces": "", "size_m": 1.0, "priority": "C",
                     "title": "", "url": "", "match": ["evilabs"]},
        "evil_link": {"kind": "model", "replaces": "", "size_m": 1.0, "priority": "C",
                      "title": "", "url": "", "match": ["evillink"]},
        "evil_img_link": {"kind": "model", "replaces": "", "size_m": 1.0, "priority": "C",
                          "title": "", "url": "", "match": ["evilimglink"]},
    }
    path.write_text(json.dumps({"version": 1, "needs": needs}, indent=2), encoding="utf-8")


def build_drop(drop):
    drop.mkdir(parents=True, exist_ok=True)
    sand = drop / "sand_test"
    make_png(sand / "Sand_1K_BaseColor.png", color=(1, 1, 1))
    make_png(sand / "Sand_2K_BaseColor.png", color=(120, 80, 40))
    make_png(sand / "Sand_2K_Normal_DX.png", color=(10, 20, 30))
    make_png(sand / "Sand_2K_Displacement.png", mode="L", color=200)
    make_png(sand / "Sand_2K_Roughness.png", mode="L", color=77)

    make_zip(drop / "Fab_WallTest_2K.zip", [
        ("Fab_WallTest_2K/Textures/WallTest_2K_BaseColor.png", png_bytes(color=(50, 60, 70))),
        ("Fab_WallTest_2K/Textures/WallTest_2K_Normal.png", png_bytes(color=(1, 2, 3))),
        ("Fab_WallTest_2K/Textures/WallTest_2K_Roughness.png", png_bytes(mode="L", color=99)),
        ("Fab_WallTest_2K/Textures/WallTest_2K_AO.png", png_bytes(mode="L", color=55)),
    ])

    statue = drop / "StatueTest"
    make_png(statue / "Statue_BaseColor.png", color=(100, 110, 120))
    make_png(statue / "Statue_Roughness.png", mode="L", color=90)
    (statue / "Statue.bin").write_bytes(b"\x00" * 12)
    make_gltf(statue / "Statue.gltf", "Statue.bin",
              ["Statue_BaseColor.png", "Statue_Roughness.png"])

    shrine = drop / "ShrineTest"
    make_png(shrine / "Shrine_BaseColor.png", color=(200, 100, 50))
    (shrine / "Shrine.bin").write_bytes(b"\x00" * 12)
    for n in range(3):
        make_gltf(shrine / ("Shrine_LOD%d.gltf" % n), "Shrine.bin", ["Shrine_BaseColor.png"])

    # F6: lod0 must be the highest-detail LOD within LOD0_TRI_BUDGET (100k tris).
    # LOD0 = 100001 tris (over), LOD1 = 100000 tris (at budget), LOD2 = 20000 tris.
    lodcap = drop / "LodCapTest"
    lodcap.mkdir(parents=True, exist_ok=True)
    make_png(lodcap / "LodCap_BaseColor.png")
    for n, count in ((0, 300003), (1, 300000), (2, 60000)):
        bin_path = lodcap / ("LodCap_LOD%d.bin" % n)
        bin_path.write_bytes(b"\x00" * (count * 12))
        make_gltf(lodcap / ("LodCap_LOD%d.gltf" % n), "LodCap_LOD%d.bin" % n,
                  ["LodCap_BaseColor.png"], tris=count)

    fbx = drop / "FbxTest"
    fbx.mkdir(parents=True, exist_ok=True)
    (fbx / "FbxTest_LOD0.fbx").write_bytes(b"not a real fbx")

    broken = drop / "BrokenTest"
    broken.mkdir(parents=True, exist_ok=True)
    (broken / "BrokenTest_BaseColor.png").write_bytes(b"not a png")

    make_zip(drop / "TrapTest.zip", [
        ("../escape.txt", b"escape"),
        ("TrapTest_BaseColor.png", png_bytes()),
    ])

    (drop / "Corrupt.zip").write_bytes(b"not a zip file")

    mystery = drop / "MysteryBox"
    mystery.mkdir(parents=True, exist_ok=True)
    (mystery / "notes.txt").write_text("hello", encoding="utf-8")

    ambig = drop / "AmbigWord"
    make_png(ambig / "AmbigWord_BaseColor.png")

    # glTF source files may not point outside their own folder (absolute, "..", or symlinks).
    outside_bin = drop / "outside.bin"
    outside_bin.write_bytes(b"\x00" * 12)
    outside_png = drop / "outside.png"
    make_png(outside_png, color=(200, 20, 20))

    evil_dotdot = drop / "EvilDotdotTest"
    make_png(evil_dotdot / "BaseColor.png")
    make_gltf(evil_dotdot / "Evil.gltf", "../outside.bin", ["BaseColor.png"])

    evil_abs = drop / "EvilAbsTest"
    make_png(evil_abs / "BaseColor.png")
    make_gltf(evil_abs / "Evil.gltf", str(outside_bin.resolve()), ["BaseColor.png"])

    evil_link = drop / "EvilLinkTest"
    make_png(evil_link / "BaseColor.png")
    os.symlink(str(outside_bin), str(evil_link / "link.bin"))
    make_gltf(evil_link / "Evil.gltf", "link.bin", ["BaseColor.png"])

    evil_img = drop / "EvilImgLinkTest"
    make_png(evil_img / "BaseColor.png")
    (evil_img / "Good.bin").write_bytes(b"\x00" * 12)
    os.symlink(str(outside_png), str(evil_img / "link.png"))
    make_gltf(evil_img / "Evil.gltf", "Good.bin", ["link.png"])


def run_importer(td, drop, out, lib_path, env):
    cmd = [sys.executable, str(IMPORTER), str(drop), "--out", str(out),
           "--library", str(lib_path)]
    return subprocess.run(cmd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          universal_newlines=True)


def call_input(call):
    idx = call.index("-i")
    return call[idx + 1]


def _write_min_glb(path):
    doc = {"asset": {"version": "2.0"}}
    j = json.dumps(doc).encode("utf-8")
    j += b" " * ((4 - len(j) % 4) % 4)
    chunk = struct.pack("<II", len(j), 0x4E4F534A) + j
    path.write_bytes(b"glTF" + struct.pack("<II", 2, 12 + len(chunk)) + chunk)


def unit_lod_logic():
    """F6: triangle counting and the lod0/lod1 budget policy, directly."""
    sys.path.insert(0, str(HERE))
    import import_megascans as im
    with tempfile.TemporaryDirectory(prefix="ms_lod_test_") as tmp:
        td = Path(tmp)
        g = td / "m.gltf"
        g.write_text(json.dumps({
            "meshes": [{"primitives": [{"attributes": {"POSITION": 0}, "indices": 1}]}],
            "accessors": [{"count": 30}, {"count": 30}],
        }), encoding="utf-8")
        assert im._gltf_triangles(g) == 10, "indexed primitive: indices count // 3"
        g2 = td / "p.gltf"
        g2.write_text(json.dumps({
            "meshes": [{"primitives": [{"attributes": {"POSITION": 0}}]}],
            "accessors": [{"count": 7}],
        }), encoding="utf-8")
        assert im._gltf_triangles(g2) == 2, "no indices: POSITION count // 3"
        g3 = td / "junk.gltf"
        g3.write_text("{not json", encoding="utf-8")
        assert im._gltf_triangles(g3) is None, "unreadable glTF is unknown, not zero"
        # No LOD fits the budget -> keep the coarsest, no simplify flag.
        over = []
        for n in (0, 1):
            p = td / ("x_LOD%d.gltf" % n)
            p.write_text(json.dumps({
                "meshes": [{"primitives": [{"attributes": {"POSITION": 0}}]}],
                "accessors": [{"count": 1000000}],
            }), encoding="utf-8")
            over.append(p)
        picks = im._pick_lods(over)
        assert len(picks) == 1 and picks[0][0].name == "x_LOD1.gltf", picks
        assert picks[0][1] is False
    print("ok lod logic")


def unit_caps():
    """F8: the zip-expansion and GLB-read caps are enforced before any I/O."""
    sys.path.insert(0, str(HERE))
    import import_megascans as im
    with tempfile.TemporaryDirectory(prefix="ms_cap_test_") as tmp:
        td = Path(tmp)
        zpath = td / "small.zip"
        make_zip(zpath, [("a.txt", b"hello"), ("b.txt", b"world")])
        orig_cap = im.MAX_UNCOMPRESSED_BYTES
        try:
            im.MAX_UNCOMPRESSED_BYTES = 5
            dest = td / "dest"
            raised = ""
            try:
                im.extract_zip(zpath, dest)
            except im.BrokenError as exc:
                raised = str(exc)
            assert "cap" in raised, "zip over the uncompressed cap must be rejected: %r" % raised
            assert not dest.exists() or not any(dest.iterdir()), "rejected zip wrote files"
        finally:
            im.MAX_UNCOMPRESSED_BYTES = orig_cap
        dest_ok = td / "dest_ok"
        im.extract_zip(zpath, dest_ok)
        assert (dest_ok / "a.txt").read_bytes() == b"hello", "zip under the cap extracts"

        glb = td / "m.glb"
        _write_min_glb(glb)
        orig_asset = im.MAX_ASSET_BYTES
        try:
            im.MAX_ASSET_BYTES = glb.stat().st_size - 1
            raised = ""
            try:
                im._unpack_glb(glb)
            except im.BrokenError as exc:
                raised = str(exc)
            assert "cap" in raised, "glb over the read cap must be rejected: %r" % raised
        finally:
            im.MAX_ASSET_BYTES = orig_asset
        doc, _ = im._unpack_glb(glb)
        assert doc.get("asset", {}).get("version") == "2.0", "glb under the cap unpacks"
    print("ok caps")


def main():
    with tempfile.TemporaryDirectory(prefix="ms_scan_test_") as tmp:
        td = Path(tmp)
        drop = td / "drop"
        out = td / "out"
        lib_path = td / "library.json"
        build_drop(drop)
        write_library(lib_path)
        drop_before = snapshot(drop)

        out.mkdir(parents=True, exist_ok=True)
        (out / "keep_me").mkdir()
        (out / "keep_me" / "x.png").write_bytes(b"keep")
        keep_entry = {"kind": "surface", "size_m": 1.0,
                      "files": {"albedo": "keep_me/x.png"}}
        (out / "manifest.json").write_text(json.dumps({"keep_me": keep_entry}), encoding="utf-8")

        fake_bin = td / "bin"
        fake_bin.mkdir()
        tool = fake_bin / "gltfpack"
        tool.write_text("#!/usr/bin/env python3\n" + FAKE_GLTFPACK, encoding="utf-8")
        os.chmod(str(tool), 0o755)
        log = td / "gltfpack.log"
        env = os.environ.copy()
        env["PATH"] = str(fake_bin) + os.pathsep + env.get("PATH", "")
        env["FAKE_GLTFPACK_LOG"] = str(log)

        r = run_importer(td, drop, out, lib_path, env)
        text = r.stdout
        assert r.returncode == 0, "importer exit %d:\n%s" % (r.returncode, text)
        assert snapshot(drop) == drop_before, "drop directory was modified"

        manifest = json.loads((out / "manifest.json").read_text(encoding="utf-8"))
        assert manifest.get("keep_me") == keep_entry, "existing manifest entry was not kept"
        for nid in ("sand_test", "wall_test", "statue_test", "shrine_test", "lodcap_test"):
            assert nid in manifest, "missing manifest entry %s\n%s" % (nid, text)
        for nid in ("broken_test", "trap_test", "fbx_test", "amb_a", "amb_b", "zeta_a",
                    "evil_dotdot", "evil_abs", "evil_link", "evil_img_link"):
            assert nid not in manifest, "unexpected manifest entry %s" % nid

        sand = manifest["sand_test"]
        assert sand["kind"] == "terrain"
        assert sand["size_m"] == 2.0
        sf = sand["files"]
        assert sf["alb_h"] == "sand_test/sand_test_alb_h.png"
        assert sf["nrm_r"] == "sand_test/sand_test_nrm_r.png"
        assert sf["albedo"] == "sand_test/sand_test_albedo.png"
        assert sf["normal"] == "sand_test/sand_test_normal.png"
        assert sf["roughness"] == "sand_test/sand_test_roughness.png"
        alb_h = Image.open(out / sf["alb_h"])
        assert alb_h.mode == "RGBA" and alb_h.size == (4, 4)
        assert alb_h.getpixel((0, 0)) == (120, 80, 40, 200), alb_h.getpixel((0, 0))
        nrm_r = Image.open(out / sf["nrm_r"])
        assert nrm_r.mode == "RGBA" and nrm_r.size == (4, 4)
        assert nrm_r.getpixel((0, 0)) == (10, 235, 30, 77), nrm_r.getpixel((0, 0))
        nrm = Image.open(out / sf["normal"]).convert("RGB")
        assert nrm.getpixel((0, 0)) == (10, 235, 30), nrm.getpixel((0, 0))
        assert Image.open(out / sf["roughness"]).convert("L").getpixel((0, 0)) == 77

        wall = manifest["wall_test"]
        assert wall["kind"] == "surface"
        wf = wall["files"]
        assert wf["albedo"] == "wall_test/wall_test_albedo.png"
        assert wf["normal"] == "wall_test/wall_test_normal.png"
        assert wf["roughness"] == "wall_test/wall_test_roughness.png"
        assert wf["ao"] == "wall_test/wall_test_ao.png"
        assert Image.open(out / wf["albedo"]).convert("RGB").getpixel((0, 0)) == (50, 60, 70)
        assert Image.open(out / wf["normal"]).convert("RGB").getpixel((0, 0)) == (1, 2, 3)
        assert Image.open(out / wf["roughness"]).convert("L").getpixel((0, 0)) == 99
        assert Image.open(out / wf["ao"]).convert("L").getpixel((0, 0)) == 55

        statue = manifest["statue_test"]
        assert statue["kind"] == "model"
        stf = statue["files"]
        assert set(stf.keys()) == {"lod0"}, stf
        assert stf["lod0"] == "statue_test/lod0.gltf"
        assert (out / stf["lod0"]).is_file()
        sdoc = json.loads((out / stf["lod0"]).read_text(encoding="utf-8"))
        assert sdoc.get("images"), "model gltf has no images"
        for img in sdoc["images"]:
            uri = img.get("uri", "")
            assert uri and not uri.startswith("data:")
            tp = out / "statue_test" / uri
            assert tp.is_file(), "missing texture %s" % uri
            assert max(Image.open(tp).size) <= 2048

        shrine = manifest["shrine_test"]
        shf = shrine["files"]
        assert shf["lod0"] == "shrine_test/lod0.gltf"
        assert shf["lod1"] == "shrine_test/lod1.gltf"
        assert (out / shf["lod0"]).is_file() and (out / shf["lod1"]).is_file()

        lodcap = manifest["lodcap_test"]
        lcf = lodcap["files"]
        assert set(lcf.keys()) == {"lod0", "lod1"}, lcf
        assert lcf["lod0"] == "lodcap_test/lod0.gltf"
        assert lcf["lod1"] == "lodcap_test/lod1.gltf"
        assert (out / lcf["lod0"]).is_file() and (out / lcf["lod1"]).is_file()

        calls = [json.loads(line) for line in log.read_text(encoding="utf-8").splitlines() if line.strip()]
        assert len(calls) == 5, calls
        for call in calls:
            for flag in ("-noq", "-tr", "-kn", "-km"):
                assert flag in call, "missing gltfpack flag %s in %s" % (flag, call)
        inputs = [call_input(c) for c in calls]
        statue_calls = [c for c in calls if "Statue.gltf" in call_input(c)]
        shrine_calls = [c for c in calls if "Shrine_" in call_input(c)]
        assert len(statue_calls) == 1 and "-si" in statue_calls[0], statue_calls
        assert len(shrine_calls) == 2, shrine_calls
        for c in shrine_calls:
            assert "-si" not in c, c
        shrine_inputs = sorted(Path(call_input(c)).name for c in shrine_calls)
        assert shrine_inputs == ["Shrine_LOD0.gltf", "Shrine_LOD1.gltf"], shrine_inputs
        lodcap_calls = [c for c in calls if "LodCap_" in call_input(c)]
        assert len(lodcap_calls) == 2, lodcap_calls
        for c in lodcap_calls:
            assert "-si" not in c, c
        lodcap_inputs = sorted(Path(call_input(c)).name for c in lodcap_calls)
        assert lodcap_inputs == ["LodCap_LOD1.gltf", "LodCap_LOD2.gltf"], lodcap_inputs

        assert "Broken (8)" in text, text
        assert "Unknown (2)" in text, text
        assert "unsafe zip path" in text, text
        assert "unsafe buffer path" in text, text
        assert "unsafe texture path" in text, text
        assert "corrupt zip" in text, text
        assert "corrupt image" in text, text
        assert "FBX only" in text, text
        for evil in ("EvilDotdotTest", "EvilAbsTest", "EvilLinkTest", "EvilImgLinkTest"):
            assert evil in text, text
        assert "MysteryBox" in text, text
        assert "ambiguous" in text, text
        p_a = text.find("zeta_a")
        p_b = text.find("amb_a")
        p_c = text.find("amb_b")
        assert p_a != -1 and p_b != -1 and p_c != -1, text
        assert p_a < p_b < p_c, "missing list is not priority A first:\n%s" % text

        man_before = (out / "manifest.json").read_bytes()
        out_before = snapshot(out)
        log_before = log.read_text(encoding="utf-8")
        r2 = run_importer(td, drop, out, lib_path, env)
        assert r2.returncode == 0, "rerun exit %d:\n%s" % (r2.returncode, r2.stdout)
        assert (out / "manifest.json").read_bytes() == man_before, "rerun changed manifest"
        assert snapshot(out) == out_before, "rerun changed output files"
        assert log.read_text(encoding="utf-8") == log_before, "rerun called gltfpack again"
        assert "already imported" in r2.stdout, r2.stdout
        assert snapshot(drop) == drop_before, "rerun modified the drop directory"

    unit_lod_logic()
    unit_caps()
    print("scan_test_import: OK")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except AssertionError as exc:
        print("scan_test_import FAILED: %s" % exc, file=sys.stderr)
        sys.exit(1)
    except Exception as exc:
        print("scan_test_import ERROR: %r" % (exc,), file=sys.stderr)
        sys.exit(1)
