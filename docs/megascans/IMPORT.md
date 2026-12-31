# Megascans importer

Imports Fab/Megascans downloads (terrain scans, surfaces, decals, glTF models) from a
drop folder into `assets/megascans/` for the game. Nothing in the drop folder is ever
modified or deleted. `assets/megascans/` is gitignored: no Megascans file may be
committed (Fab Standard License, public repo).

## Usage

```sh
# downloads saved by hand in ~/Megascans (folders or .zip files)
python3 tools/import_megascans.py
# or explicitly:
python3 tools/import_megascans.py ~/Megascans --out assets/megascans --library data/scan_library.json
```

Requirements: Python 3 with Pillow (`pip install pillow`) and `gltfpack`
(`npm i -g gltfpack`). The output is:

- `assets/megascans/<need_id>/...` — resized textures (<= 2048, power of two) and
  `lod0.gltf` / `lod1.gltf` models
- `assets/megascans/manifest.json` — merged, paths relative to `assets/megascans/`
  - terrain: `alb_h` (albedo RGB + height A, flat 128 if no height), `nrm_r`
    (OpenGL normal RGB + roughness A), plus `albedo`, `normal`, `roughness`
  - surface/decal: `albedo`, `normal`, `roughness`, optional `ao`, `opacity`
  - model: `lod0`, optional `lod1`

DirectX-named normal maps are flipped to OpenGL. ORM maps are unpacked
(AO = R, roughness = G). Models are packed with `gltfpack -noq -tr -kn -km`
(plus `-si 0.25` when the download has no LOD files); FBX-only downloads are
reported as unsupported — re-export them as glTF from Fab.

The run is idempotent: already-imported needs are skipped and the manifest is merged.
The report lists imported, missing (priority A first), oversized, unknown/ambiguous
and broken downloads. Exit code is 0 unless the script itself cannot run.

## Self-test

```sh
python3 tools/scan_test_import.py
```

Uses tiny generated fixtures in a temp dir (never real scans); exits 0 on success.
