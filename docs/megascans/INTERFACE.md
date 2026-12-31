# ScanLibrary — how to use Megascans scans in world code

`ScanLibrary` (scripts/graphics/scan_library.gd, all static) is the only way to touch scans.
It reads `data/scan_library.json` (the needs, committed) and `assets/megascans/manifest.json`
(what was actually downloaded, written by `tools/import_megascans.py`, gitignored). With no
manifest — the default on every clone — every call answers exactly what the code used before
(Poly Haven textures, procedural materials), so world code never needs an `if` for it.

Every key is either a **need id** (`"fern"`, `"ground_forest"`) or the **Poly Haven slug it
replaces** (`"fern_02"`, `"forrest_ground_01"`); both resolve to the same scan.

Missing, broken or half-listed files fall back silently (one `push_warning` per session at
most). Never script-error around a scan: just call and use the answer.

## The calls

| Call | Returns | Use it for |
|---|---|---|
| `has_scan(key) -> bool` | true when the scan is downloaded | nothing usually — prefer using the answer directly |
| `texture(key, kind) -> Texture2D or null` | albedo/normal/roughness/ao/opacity (terrain: `alb_h`/`nrm_r` also work as `albedo`/`normal`) | triplanar ground, decal alphas, custom shaders |
| `size_m(key) -> float` | real-world metres one texture tile covers | uv scale: `1.0 / size_m` |
| `model_path(key, lod := 0) -> String` | lod file path, `""` when there is no model | rare; prefer `meshes()`/`multimesh()` |
| `material(key, fallback := null) -> Material` | scan material, else today's Poly Haven material for the slug, else `fallback`, else plain | one-liner materials, decals (opacity folded into alpha) |
| `triplanar_material(key, tint := Color(1,1,1), tile_m := 0.0) -> BaseMaterial3D or null` | world-space triplanar albedo + normal (and ORM/roughness when the scan has it), tinted; `tile_m` = metres per texture tile (`0` = `size_m(key)`); `null` when the need has no downloaded scan | procedural meshes only (peaks, ridges, snow/leaf covers): keep your old material when it is `null` |
| `multimesh(key, transforms: Array[Transform3D], visibility_end := 0.0) -> Node3D or null` | a Node3D holding one `MultiMeshInstance3D` per LOD with every transform in it; the scan sits centred, bottom on y=0 | foliage/prop instancing |
| `meshes(key, lod := 0) -> Array` | `{"mesh", "local", "material"}` per mesh in the scan | custom batching (what dressing/scenery use) |

`texture()` also reads the texture folder of a CC0 model (`models/<slug>/textures/<slug>_diff_1k.jpg`,
`_nor_gl_1k.jpg`, `_arm_1k.jpg`), so `rock_cliff` (mountainside) and `rock_formation`
(rock_face_01) answer albedo/normal/arm as well as `meshes()`; `material()` and
`triplanar_material()` use that first, then `textures/<slug>/`, and fall back to the need's
`replaces` Poly Haven slug only in `material()`.

`visibility_end`: `0` = always visible, lod0 only. `> 0` = lod0 covers `0..end` metres,
lod1 (when the scan has one) `end..2*end`. Add the returned node to the world like any
other node; it is one draw call per LOD.

## Examples

Voxel ground with triplanar scans (the world team's ground):

```gdscript
var tex := ScanLibrary.texture("ground_forest", "albedo")   # null without a download
if tex != null:
    mat.albedo_texture = tex
    mat.uv1_triplanar = true
    mat.uv1_world_triplanar = true
    mat.uv1_scale = Vector3.ONE / ScanLibrary.size_m("ground_forest")
var nor := ScanLibrary.texture("ground_forest", "normal")
if nor != null:
    mat.normal_enabled = true
    mat.normal_texture = nor
```

Foliage instancer:

```gdscript
var mm := ScanLibrary.multimesh("fern", transforms, 30.0)   # transforms: Array[Transform3D]
if mm != null:
    world.add_child(mm)          # lod0 0..30 m, lod1 30..60 m
# no scan? mm is null — keep your procedural fallback
```

Decal (moss/leaf/crack), opacity handled for you:

```gdscript
var mat := ScanLibrary.material("moss_patch")   # transparent, alpha from the opacity map
```

## Ground textures by need id (biomes)

Terrain3D layers (scripts/world.gd `_terrain_textures`) ask for the **replaced Poly Haven
slug** (`forrest_ground_01`, `rock_face_03`, `leafy_grass`, `brown_mud_leaves_01`,
`monastery_stone_floor`): `has_scan(slug)` is true only while that need has a downloaded scan,
and the layer keeps its own Poly Haven `_alb_h`/`_nrm_r` files otherwise. A biome picks the
ground layers it wants by asking for a **need id** instead:

```gdscript
# terrain layer albedo/normal for a need id; null when it is not fetched -> keep the biome's
# own Poly Haven layer. uv_scale = 1.0 / ScanLibrary.size_m("ground_forest_high")
var alb := ScanLibrary.texture("ground_forest_high", "alb_h")   # forest_floor
var nrm := ScanLibrary.texture("ground_forest_high", "nrm_r")
var tint := Color(1.17, 1.15, 1.10)  # layer tint; lift it when the scan is darker than the old layer
```

- Pale weathered stone for columns and steps: `carved_stone` (`rock_08`, 2 m tile, surface,
  no `replaces`) — `material("carved_stone")` / `triplanar_material("carved_stone")` answer
  null/plain and callers keep their fallback until `tools/fetch_assets.py` downloads it.
- `ground_forest` (the start area's mossy forest floor) has `"cc0": ""`: it no longer swaps the
  original `forrest_ground_01` ground; a Megascans `ground_forest` in the manifest still wins
  (the manifest is checked first). `forest_floor` stays pinned on `ground_forest_high` for
  higher-ground layers, and `snow` (`snow_02`) / `red_leaf_ground` (`dry_decay_leaves`) are the
  height-band needs used on the far peaks.
- Snow and dry leaf litter on the far peak tops are `triplanar_material("snow")` and
  `triplanar_material("red_leaf_ground")` on an alpha/height-blended cover shell (`Scenery`
  `PeakCover`); the far ridges use `triplanar_material("rock_cliff")` (else `rock_surface`);
  peak towers and floating mountains add the `rock_cliff` (mountainside) / `rock_formation`
  (rock_face_01) scan meshes; the nearest peak pines use `pine_tree` (`pine_sapling_small`)
  scaled up in a MultiMesh with a visibility range. Every one of these is skipped (old
  procedural mesh/material stays) when the CC0 files are missing.
- Conifers for the world (replacing the toy-cone pines): `conifer_small` (`fir_sapling`),
  `conifer_medium` (`fir_sapling_medium`) and `conifer_young` (no CC0 source yet — returns
  null/empty and callers keep their fallback). `tools/cc0_pins.json` pins the Poly Haven
  sources and gltfpack writes `<slug>_lite.gltf` at about 8-15k triangles with the leaf
  `alphaMode`/`alphaCutoff` copied back from the source glTF (gltfpack drops it). Models live
  in `models/<slug>/` with their textures in `models/<slug>/textures/`.

## Rules

- Keys come from `data/scan_library.json`; add a need there (with `replaces`, `size_m`,
  `priority`, `match` words) before asking for it.
- Never commit anything from `assets/megascans/` — names, links and our settings only.
- Tests: `tests/test_scan_library.gd` builds fixtures in `user://` and points the library
  at them with `ScanLibrary.set_root(dir)`; production code never calls `set_root`.