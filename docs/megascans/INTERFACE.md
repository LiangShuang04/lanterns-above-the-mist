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
| `multimesh(key, transforms: Array[Transform3D], visibility_end := 0.0) -> Node3D or null` | a Node3D holding one `MultiMeshInstance3D` per LOD with every transform in it; the scan sits centred, bottom on y=0 | foliage/prop instancing |
| `meshes(key, lod := 0) -> Array` | `{"mesh", "local", "material"}` per mesh in the scan | custom batching (what dressing/scenery use) |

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

## Rules

- Keys come from `data/scan_library.json`; add a need there (with `replaces`, `size_m`,
  `priority`, `match` words) before asking for it.
- Never commit anything from `assets/megascans/` — names, links and our settings only.
- Tests: `tests/test_scan_library.gd` builds fixtures in `user://` and points the library
  at them with `ScanLibrary.set_root(dir)`; production code never calls `set_root`.