# NEEDS — what the game needs from 3D scans

Document only, no code. Inventory of every surface, model and decal the game shows today
(and the biomes the endless world will need), with where each one lives in code, what
stands in for it now, and what scan should replace it.

## Ground rules

- **Theme:** Chinese mountain, temple and forest (xianxia). Nothing modern: no concrete,
  rust, corrugated iron, tyres, jerrycans, cars, road barriers.
- **License:** scans come from Fab/Megascans (Fab Standard License) — **never commit them**;
  the repo ignores `/assets/megascans` (`.gitignore:13-14`). Suggested layout mirrors the
  Poly Haven tree: `assets/megascans/textures/<slug>/<slug>_1k.*` and
  `assets/megascans/models/<slug>/…`, so `Materials.TEX_ROOT` (scripts/graphics/materials.gd:53),
  `Dressing.MODELS/TEX` (scripts/dressing.gd:7-8), `Scenery.SCAN_PATHS`
  (scripts/graphics/scenery.gd:21) and `world.gd.TEX` (scripts/world.gd:6) each gain a
  second search root with Poly Haven kept as fallback.
- **Tint pipeline:** every scan albedo is desaturated once and re-tinted per use
  (scripts/graphics/materials.gd:181-279), so scans do not need to match the final colour —
  shape, grain and normal character matter, hue is ours.
- **Current baseline is wasteland-era.** `tools/fetch_assets.py:15-33` pins the Poly Haven
  set (concrete, rust, corrugated iron, denim/jersey cloth, tyres, jerrycans, a covered car,
  road barriers). The theme switch left those in place; they are all placeholders now.
- **What is already good:** `monastery_stone_floor`, `mossy_rock`, `forrest_ground_01`,
  `rock_face_03`, `pine_bark` (fetched, unused — tools/fetch_assets.py:20),
  `weathered_brown_planks`, `rough_linen`, `brown_leather`, `rock_07`, `rock_moss_set_01`,
  `fern_02`, `grass_medium_01`, `dead_tree_trunk`, `dry_branches_medium_01`.
- **Where surfaces come from:**
  - Ground: Terrain3D layers — scripts/world.gd:91-130, painted by scripts/dressing.gd:42-67
    and scripts/graphics/ground_paint.gd (5 layers: forest, rock, grass, mud, paving).
  - Material library: 15 kinds → Poly Haven slugs — scripts/graphics/materials.gd:57-168
    (dresses every Sculta enemy/player/weapon mesh and the whole temple).
  - Scenery: scans + procedural meshes — scripts/graphics/scenery.gd (karst, peaks, pines,
    bamboo, ferns, grass, boulders, spring pool).
  - Ruins/props: scripts/dressing.gd (`scatter`, `dress_ruin`, `far_ridges`).
  - Temple: procedural — scripts/graphics/sect_temple.gd (pagoda, gate, lanterns, columns).
  - Decals/FX: pooled `Decal` nodes with generated splat textures
    (scripts/weapons/weapon_impacts.gd:64-83, scripts/combat/spell_vfx.gd:740-760),
    rain puddle shader (scripts/graphics/rain.gd:12).

Impact = how much a real scan changes what the player sees: **high** = dominant surfaces /
first impression, **mid** = clearly visible up close, **low** = rare or shader-safe.

## A. Ground layers (Terrain3D)

| # | Need | Where used | Today | Scan to use | Impact |
|---|------|-----------|-------|-------------|--------|
| 1 | Forest floor litter | scripts/world.gd:93, scripts/graphics/ground_paint.gd:10 (LAYER_FOREST) | Poly Haven `forrest_ground_01` (European broadleaf litter) | Mountain-forest floor: pine needles + broadleaf litter + moss patches, grey-green | high |
| 2 | Slope rock | scripts/world.gd:94, ground_paint.gd:11 (LAYER_ROCK) | `rock_face_03` | Granite/gneiss mountain rock, large grain, for steep slopes | mid |
| 3 | Mountain grass | scripts/world.gd:95, ground_paint.gd:12 (LAYER_GRASS) | `leafy_grass` (lawn-like) | Dry mountain meadow turf, yellow-green, fine grain | high |
| 4 | Wet mud | scripts/world.gd:96, ground_paint.gd:13 (LAYER_MUD) | `brown_mud_leaves_01` | Wet earth with leaf debris (basins, marsh, rain darkening) | mid |
| 5 | Temple paving | scripts/world.gd:97, ground_paint.gd:14 (LAYER_PAVING) | `monastery_stone_floor` — **fits already** | Keep; add a second flagstone-with-moss variant for variety | high |
| 6 | Track / gravel path | scripts/dressing.gd:42-67 (paint_ground base+overlay+track) | `coast_sand_01` + `dry_ground_rocks` (beach sand, wrong biome) | Dry dirt/gravel mountain path with pebbles | high |
| 7 | Stony hardpan patches | scripts/dressing.gd:54-58, 65-67 | `dry_ground_rocks` overlay | Stony dirt patch blend (can share #6's pebble set) | mid |

## B. Terrain dressing & scenery

| # | Need | Where used | Today | Scan to use | Impact |
|---|------|-----------|-------|-------------|--------|
| 8 | Pebbles & scree (700 placed) | scripts/dressing.gd:527-541 (`rock_07` instancing) | `rock_07` (tinted grey) | Granite pebble/scree set, 3-5 shapes, one atlas | mid |
| 9 | Mossy boulders | scripts/graphics/scenery.gd:435, 779 (`rock_moss_set_01`) | `rock_moss_set_01` — good fit | Keep; add large mossy granite boulder for groves | mid |
| 10 | Solid boulders | scripts/dressing.gd:579-586 | `namaqualand_boulder_02` (African desert) | Rounded karst/granite boulder with moss skirt | mid |
| 11 | Karst towers (near/mid/far rings) | scripts/graphics/scenery.gd:1083-1312, specs 1520-1523; textures 14-16 | Procedural noise cones triplanar-mapped with `rocky_terrain_02`/`rock_face_03`/`dry_ground_rocks` | Karst limestone cliff faces (Guilin-style towers), tiling + 2-3 patch models for ledges/overhangs | **high** |
| 12 | Cliff band asset | scripts/graphics/scenery.gd:14-16, 289-311; `namaqualand_cliff_01` fetched but unused (tools/fetch_assets.py:33) | Unused desert cliff scan | Sheer karst cliff wall scan for tower sides (replaces triplanar smear) | **high** |
| 13 | Far ridge backdrop | scripts/dressing.gd:677-728 (far_ridges, tint 0.66,0.56,0.45) | `rocky_terrain_02` triplanar on low-poly ridges | Layered mountain ridge silhouettes; rock scan with blue-grey haze tint | **high** (visible everywhere) |
| 14 | Floating mountain | scripts/graphics/scenery.gd:1409-1492 | Procedural, same rock textures | Reuse #11 karst scan; moss/grass top card | mid |
| 15 | Peak material | scripts/graphics/scenery.gd:1493-1510, title peaks scripts/ui/menus/title_diorama.gd:93-106 | Procedural `_fallback_texture`/`rocky_terrain_02` | Pale granite with faint snow-cap blend for high peaks | mid |
| 16 | Pine trees | scripts/graphics/scenery.gd:1313-1408 (`_add_tree`, `_cone`, `_pine_mesh` 1358) | 2-tone procedural cones; `pine_bark` fetched but unused (tools/fetch_assets.py:20) | Scanned pine trunk texture + branch/foliage cards (gnarled huangshan-style pine), or Sculta trunk + foliage scans | **high** |
| 17 | Bamboo groves | scripts/graphics/scenery.gd:587-658 (`_bamboo_mesh`), 659-727 (`_build_groves`); bamboo kind = `cotton_jersey` (!) scripts/graphics/materials.gd:64-69 | Procedural stalks; **T-shirt knit as bamboo skin** | Bamboo culm scan (green/yellow) + leaf sheaf cards + bamboo-leaf litter ground | **high** |
| 18 | Ferns | scripts/graphics/scenery.gd:936-1005 (scan), fallback 846-882 | `fern_02` scan — fits | Keep; add darker maidenhair variant for caves/gorges | mid |
| 19 | Grass tufts | scripts/graphics/scenery.gd:1006-1082 (scan), fallback 883-926, tint 1504 | `grass_medium_01` | Clump grass with seed heads, recolorable per biome | mid |
| 20 | Herbs / scrub | scripts/dressing.gd:543-544 (`weed_plant_02` tinted golden, `shrub_02`/`shrub_04` impostor cards) | Desert weed/scrub scans | Mountain herb clumps + leafy shrub (the impostor pipeline scripts/dressing.gd:361-435 recolors them) | mid |
| 21 | Fallen wood | scripts/dressing.gd:563-570 | `dead_tree_trunk`, `dry_branches_medium_01` — OK | Keep; add moss-covered fallen log (forest biome) | mid |
| 22 | Roots | — (nothing today) | — | Gnarled surface roots / hanging root curtain (old trees, cave mouths) | low |
| 23 | Moss clumps | scripts/graphics/sect_temple.gd:634-641 (`_moss_clumps`, green blobs); `mossy_rock` in stone slugs scripts/graphics/materials.gd:71 | Procedural green tufts + rock texture | Moss clump cards / moss ground patch scan for stone edges | mid |
| 24 | Mushrooms | — (item `blighted_mushroom_cap` is a capsule, scripts/pickup.gd:82-89) | — | Shelf-fungus / lingzhi cluster on logs (cave + forest) | low |
| 25 | Spring pool bed | scripts/graphics/scenery.gd:529-563 (`_pool_bed_mesh`) | Procedural basin, tinted | Pebble/gravel pool-bed scan under the water shader | low |
| 26 | Waterfall foam | scripts/graphics/ambient_life.gd:145-254 (ribbon meshes) | Procedural ribbons + streak texture | Foam/edge decal card at fall base | low |

## C. Temple & ruins architecture

| # | Need | Where used | Today | Scan to use | Impact |
|---|------|-----------|-------|-------------|--------|
| 27 | Ruin walls (trim sheet) | scripts/dressing.gd:100-118 (`ruin_material`), `dress_ruin` 127-257, slabs 546-561, hooked from scripts/world.gd:201-207 | `trim_ruin` trim sheet = `concrete_wall_008` + `rusty_metal_02` (wasteland!) | Trim sheet: weathered temple stone/brick + dark timber band, same 2-in-1 layout | **high** |
| 28 | Whitewashed plaster / rammed earth | — (walls are concrete today) | — | Lime-plaster wall + rammed-earth wall scans (temple walls, village houses) | **high** |
| 29 | Stone steps | — (landmarks name a Lantern Stair, data/landmarks.json:127-134; temple dais is boxes) | Procedural `stone` boxes | Worn granite step unit (scan + step mesh); stair runs replace ramps | **high** |
| 30 | Pillars / columns | scripts/graphics/sect_temple.gd:498-633 (`_place_column` 588), ruin pillars scripts/dressing.gd:127 (`pillar: bool`) | Procedural cylinders with `stone` material | Carved stone pillar scan (drum base, ring bands); simple mesh with the scan | **high** |
| 31 | Roof tiles | scripts/graphics/materials.gd:74-78 (roof_tile = `monastery_stone_floor` stand-in), `_roof` scripts/graphics/sect_temple.gd:801-896, flat colour in scripts/ui/menus/title_diorama.gd:111-112 | Stone-floor texture / plain dark blue-grey | Glazed temple roof tile scan (dark + green-glazed variants); tile-row normal sells the roof | **high** |
| 32 | Planks & timber | scripts/graphics/materials.gd:57-63 (wood = `weathered_brown_planks`, fallback concrete), temple beams/doors sect_temple `_box("wood")`, crates scripts/pickup.gd:92-95 | Weathered planks — OK | Keep planks; add dark lacquered/aged structural timber for beams and doors | mid |
| 33 | Brick | — | — | Grey/green brick for wells, kilns, pagoda bases | mid |
| 34 | Bronze (patinated) | scripts/graphics/materials.gd:85-89 + noise verdigris 266-272, 574-579; bells/lanterns/incense burners sect_temple `_cyl("bronze")`; canteens/gongs | `metal_plate`/`rusty_metal_02` + procedural verdigris | Aged bronze with real verdigris patina (bell, incense burner, ornaments) | **high** |
| 35 | Iron (forged) | scripts/graphics/materials.gd:90-93; blades, chains, enemy constructs | Same rusty metal slugs | Forged dark iron, light forge-scale (not rust) | mid |
| 36 | Rope & cord | scripts/graphics/materials.gd:158-159 (rope→cloth `denim_fabric`); charm cords, bell ropes, banners | Denim/jersey as rope | Hemp rope coil + prayer-banner cloth (red/gold, patterned) | **high** |
| 37 | Silk / brocade | scripts/graphics/materials.gd:94-98 (silk = `rough_linen`/jersey/denim); robes scripts/character/robe_dyes.gd:114 | Linen stand-in | Silk-brocade scan with sheen for robes, sashes, canopies | mid |
| 38 | Paper lanterns | scripts/graphics/sect_temple.gd:405-497, scripts/ui/menus/title_diorama.gd:419-543 (the title screen's nine lanterns) | Plain emissive cylinders | Red paper lantern: scan or Sculta build + translucent paper texture | **high** |
| 39 | Pottery / ceramics | scripts/pickup.gd:58-67 (`jar`/`bottle` = two cylinders, flat colour); item looks data/items.json (`jar`, `bottle`, `can` shapes) | Untextured primitives | Glazed celledon jar + coarse earthenware scan (pots, urns, jars) | mid |
| 40 | Jade & stone ornaments | scripts/graphics/materials.gd:79-84 (jade = `marble_01` + subsurf trick) | Marble stand-in | Translucent jade/nephrite scan for pendants, idols, bell cores | mid |
| 41 | Market/stall props | — (ruins only stubs, data/landmarks.json:2-83) | — | Wood stall frame, awning cloth (reuse #36), crates, scale (Sculta + scans) | mid |
| 42 | Incense & shrine fittings | sect_temple boxes/cylinders | Procedural | Bronze incense burner (#34), offering bowls (#40), ash | low |

## D. Characters, enemies, items (textures; meshes are Sculta)

| # | Need | Where used | Today | Scan to use | Impact |
|---|------|-----------|-------|-------------|--------|
| 43 | Beast hide / fur | scripts/graphics/materials.gd:108-112 (hide = `fabric_leather_02`/`brown_leather`) | **Leather as fur** for all beasts (pangolin, heron, rimebelly toad…) | Short-fur hide scan, tintable (red/white/black variants by tint) | **high** |
| 44 | Bone / horn / teeth | scripts/graphics/materials.gd:113-117 (bone = `marble_01`) | Marble stand-in | Bone + horn scans (antler king, slagtusk) | mid |
| 45 | Scale skin | hide kind (above) | Leather | Reptile/fish scale scan (serpent, mistsea ray) | mid |
| 46 | Robe cloth & dyes | scripts/character/robe_dyes.gd:114 re-tints the silk scan | Linen stand-in | Shares #37 silk scan | mid |
| 47 | Leather gear | scripts/graphics/materials.gd:103-107 (`brown_leather`) | Fits | Keep; add dark oiled leather variant | low |
| 48 | Worn rust/cloth fallback | scripts/enemies/enemy.gd:166-174 (worn.gdshader), scripts/pickup.gd:129-152 (rust detail on pickups) | `rusty_metal_02` + `cotton_jersey` | Replaced by #34/#35/#36 (fallback can retire when those land) | low |
| 49 | Blade steel | pickups + weapon models (weapons are wasteland Sculta builds — rebar/pipe, being redone by the weapons team) | Rusty metal + flat colours | Polished steel with hamon-friendly grain; silk wrap (#37) for grips | mid |
| 50 | Talisman paper | notes/scroll items (flat colour boxes today) | Plain colour | Rice-paper scan for scrolls, talismans, book covers | low |

## E. FX & decals

| # | Need | Where used | Today | Scan to use | Impact |
|---|------|-----------|-------|-------------|--------|
| 51 | Blood / dust / scorch splats | scripts/weapons/weapon_impacts.gd:64-83 (`_make_splat_texture`), 24 pooled Decals | Procedural radial-gradient splats | Proper splatter alpha decals (blood on stone/soil, dust poof, scorch) | mid |
| 52 | Spell ground decal | scripts/combat/spell_vfx.gd:740-760 (`_make_decal`), pool line 23 | Procedural rune disc | Original rune-circle alpha texture (drawn, not scanned — but needs art budget) | mid |
| 53 | Falling leaves & petals | scripts/graphics/ambient_life.gd:359-386 (`_leaf_texture`) | Procedural leaf/petal sprite | Maple leaf + blossom petal cards, recolored per biome (red-leaf forest) | mid |
| 54 | Rain puddles & wetness | scripts/graphics/rain.gd:12 (puddle shader), weather wetness scripts/graphics/weather.gd:9-10, 281-285 | Shaders — fine | No scan needed; optional puddle-edge foam decal | low |
| 55 | Dust motes & veil | scripts/dressing.gd:731-839 (`dust`, `_soft_dot`, `_veil_texture`) | Procedural sprites — fine | None (keep procedural) | low |

## F. Sky & atmosphere

| # | Need | Where used | Today | Scan to use | Impact |
|---|------|-----------|-------|-------------|--------|
| 56 | Sky | scripts/graphics/sky_dome.gd:1-26 + shaders/sky_cultivation.gdshader, driven by scripts/graphics/day_night.gd:3-5 and atmosphere.gd:2-7 | Original procedural sky — keep | None; the fetched `wasteland_clouds_puresky_2k.hdr` (tools/fetch_assets.py:26) is unused now and can be dropped | low |
| 57 | Cloud sea | scripts/graphics/ambient_life.gd:12-16 (6 shells) | Procedural shells — fine | None | low |

## G. Title diorama (first thing players see)

| # | Need | Where used | Today | Scan to use | Impact |
|---|------|-----------|-------|-------------|--------|
| 58 | Diorama materials | scripts/ui/menus/title_diorama.gd:108-142 | `rocky_terrain_02` ground, `concrete_wall_008` stone, **flat colours** for roof/tile/pine/trunk/bamboo/leaf/robe/sash/hair/sheath (86-127) | Reuse temple scans (#28/#31/#16/#17) + silk (#37) once they land; material list is central, so it inherits improvements for free | **high** |
| 59 | Diorama peaks & islands | title_diorama.gd:193-255 (`_peak_mesh`), 256-335 (`_island_meshes`) | Procedural + `rocky_terrain_02` | Share #15 peak granite scan | mid |

## H. Biomes of the coming endless world

Each biome reuses the base set above plus a few signature additions. New scans marked **(new)**.

| # | Biome | Needs beyond the base set | Impact |
|---|------|---------------------------|--------|
| 60 | Mist valley | Valley litter (#1), karst (#11-12), valley pines (#16), river pebbles **(new: smooth river-stone set)**, mist stays shader-driven | high |
| 61 | Bamboo forest | Bamboo culm + leaves **(new)** (#17), bamboo-leaf litter floor **(new)**, cut stumps **(new)**, mossy stones (#9) | **high** |
| 62 | High peaks | Bare granite (#15), scree slopes **(new)**, snow patches (#63), gnarled wind-pine variant **(new)**, ice shards **(new)** | **high** |
| 63 | Snow | Snow ground **(new)**, snow-on-rock **(new)**, snow-dusted pine cards **(new)**, frozen pool surface (shader) | **high** |
| 64 | Marsh | Reeds/sedge clumps **(new)**, peat + algae ground **(new)**, dead snags (#21), duckweed decal **(new)** | mid |
| 65 | Red-leaf forest | Red maple canopy cards **(new)**, maple trunk **(new)**, red leaf-litter ground **(new)** — the #1 photo-stop biome | **high** |
| 66 | Caves | Wet cave rock **(new)**, stalactite/stalagmite set **(new)**, root curtains (#22), glowing moss **(new)**, cave gravel floor **(new)** | mid |

## The 25 highest-impact needs, ranked

1. **Karst cliff & tower scans** (#11-12) — the whole skyline is procedural noise today.
2. **Glazed temple roof tiles** (#31) — roofs are stone-floor texture / flat colour.
3. **Bamboo culm + leaf cards** (#17, #61) — groves are T-shirt-knit-textured cylinders.
4. **Pine trunk + foliage cards** (#16) — trees are 2-tone cones; `pine_bark` sits unused.
5. **Worn granite steps** (#29) — the Lantern Stair is landmark text only.
6. **Carved stone pillars** (#30) — temple columns are bare cylinders.
7. **Temple stone/timber trim sheet** (#27) — every ruin wears concrete-and-rust.
8. **Whitewashed plaster / rammed earth** (#28) — no proper temple wall exists.
9. **Far ridge backdrop** (#13) — permanent horizon behind everything.
10. **Mountain grass turf** (#3) — ground reads as lawn.
11. **Forest-floor litter** (#1) — dominant ground under the pines.
12. **Dirt/gravel track** (#6) — beach sand where the path should be.
13. **Red paper lantern** (#38) — the title screen's signature object is a glowing tube.
14. **Patinated bronze** (#34) — bells, burners, ornaments all wear rusty steel.
15. **Beast hide/fur** (#43) — every animal enemy currently wears leather.
16. **Bamboo-leaf litter floor** (#61) — completes the bamboo biome.
17. **Snow ground + snow-on-rock** (#63) — unlocks the high-peaks biome.
18. **Red maple canopy, trunk, red litter** (#65) — the red-leaf forest showcase biome.
19. **Silk brocade** (#37) — robes, sashes, banners, canopies share one linen stand-in.
20. **Hemp rope + prayer-banner cloth** (#36) — ropes are denim today.
21. **Monastery paving variant with moss** (#5) — already good; one variant doubles its reach.
22. **Carved jade** (#40) — idols/pendants read as marble.
23. **Glazed ceramic jars** (#39) — every potion/ingot container is a grey cylinder.
24. **Cave set: wet rock, stalactites, glow moss** (#66) — needed by the coming cave biome.
25. **Splat decal set (blood/dust/scorch)** (#51) — combat feedback currently drawn by a gradient.
