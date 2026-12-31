# Story 003 — endless world: recommendation and migration plan by team

> Team: world · engine programmer · 2027-01-01 · plan-only, no code changed. Evidence:
> data/world_gen/validation.md (measured), scripts/world_gen/ground.gd (read-only),
> CONTRACT.md, data/map_travel.json, data/world_gen/blocks.json, rg inventory (§3). Owners:
> CONTRACT.md teams + validation.md §2 map (world/core, story, gameplay, graphics).

## 1. Recommendation: GO WITH CONDITIONS

The dual-layer voxel world (smooth VoxelLodTerrain + block VoxelTerrain, ground.gd:1-9) is
measured working. Numbers behind "go" (all validation.md §4): streaming to 10/50/200 km
ready in 8-10 frames each; float32 spacing 0.98/3.91/15.63 mm at 10/50/200 km, X19 coords
±262 km (ground.gd:78-80); a 172 km dig + exact-id block survived save_edits() and a fresh
process, tunnel/hut standable cross-process; 3 km walk (425 s) + 3 km fly (437 s), 0
falls/deaths/teleports; same seed 1337 bit-exact 18/18 (different seed diverges 6/18);
tiled Recast 4×4 bake 46.8 ms, per-tile avg 1.84 / worst 2.48 ms, edited-tile re-bake
2.94 ms, edit→queryable 106.9 ms; current-world route queries avg 0.021 / p95 0.065 ms.

Conditions before milestone 2 merges: (1) §2's open items accepted by name or fixed by the
owners in §4; (2) all 275 real Terrain3D lines (§3) migrate, one small hook per team
(CONTRACT.md); (3) navigation stays tiled Recast, VoxelAStarGrid3D stays out until its
walkable-cell convention is resolved (§7.4); (4) gates green: seed/persist/precision tests
(green on the prototype, §4), headless 3 km walk/fly, manager-run windowed shots, perf
within +1.5 ms (CONTRACT.md check 5).

## 2. What the architecture does NOT solve (biggest risks)

All measured (validation.md unless noted):
1. **Edits are LOD0-local: smooth 32 m, blocky 64 m** around the viewer — dig/place_block
   return false beyond (§7.1, tools/world_gen_edits.gd). The UI must not promise far edits.
2. **No origin shift for the generator.** base_height_at is analytic and ignores node
   transforms while physics collision follows the node — shifting desynchronises logical
   queries from collision (§7.3). shift_origin() exists (ground.gd:1493) but generator
   inputs stay logical, so it gains nothing (ground.gd:15-21). Far coordinates mean
   absolute coords + viewer streaming (measured to 200 km), never node offsets.
3. **Foliage and scenery do not follow edits, and most is near-spawn-only that does not
   stream with distance** — checked in ground.gd: the only streamed foliage layer is the
   VoxelInstancer FOLIAGE library (ground.gd:41-51, 639-683, CLIPBOX :555). Everything
   else is static MultiMesh/MeshInstance built once in _ready from base_height_at and never
   moves with dig/raise or the viewer: NEAR_FOLIAGE within 40 m (ground.gd:57-68, 832),
   rock clusters 42-120 m (:71-73, 955), groves ≤140 m (:74, 1076), pines 48-210 m
   (:75-76, 1149), karst ~104-196 m (:1218-1229, 1211). They fade (visibility_range_end
   120/160/190/270 m, :934, :1069, :1143, :1203) — fading is not streaming: past ~270 m
   only instancer foliage and smooth terrain remain.
4. **VoxelAStarGrid3D unusable:** air-only grid crashes the engine (bitset assertion);
   populated grid returns no path (convention unresolved); smooth-layer coverage not in
   the API (§3, §7.4).
5. **Recast is 2.5D per region:** tunnels need per-level regions (§7.5); tile seams need
   2.5 m padding + ~60 frames sync wait before queries (§4).
6. **height_at/query_height are topmost-only** — enclosed edits invisible from above by
   design (§7.6); interiors need raycast (ground.gd:1949) or physics rays.
7. **is_ready_at can pass via the smooth layer while block collision lags ~160 ms** —
   spawn code must wait for the effect; beasts spawned too early fall through the world
   (measured, §7.7).
8. **Flight bounds default to the valley box:** WALL_LIMIT 59.5 / CEILING 25.0
   (scripts/character/sword_flight.gd, §7.8); any world using flight must call set_bounds().
9. **The 64×64 explored-fog grid is tied to the ±64 m map** (CONTRACT.md round-2 map row);
   the map team must re-derive it for the new extent.
10. **Terrain3D painting has no voxel equivalent yet:** dressing.gd control/colour writes
    (20 lines) and ground_paint.gd (7) need a block-layer/shader replacement — a design
    decision, not a drop-in swap.

## 3. Terrain3D consumers — full inventory (AC-2)

Command (rg not installed in this shell; grep -rnE, same pattern):
`grep -rnE "Terrain3D|terrain\.data|get_height" scripts tools tests scenes` → **326 lines**.

Coverage: **275 real-use lines in 55 files, all listed below — 275/275 covered.** The other
51 lines need no migration: 35 Image/Font `get_height` false positives (scripts:
item_art.gd:468, world_map.gd:387, trace_screen.gd:268/271/273, scan_library.gd:349,
materials.gd:474; tools: 17 shot/icon lines; tests: 11 lines — test_slots:550,
test_graphics_ruins:117, test_item_art:57, test_release:289, test_graphics_temple:333,
test_graphics_rain:55/62/65/72/124/519); 12 comment/credits/meta lines (title_screen.gd:14,
sword_flight.gd:55, map_art.gd:20/24, world.gd:12/173, navigation_probe.gd:150,
test_export.gd:72/79, test_release.gd:142, test_flight.gd:531, test_world_gen_nav.gd:3);
4 install-plumbing lines (tools/install_addons.sh:10/20/21, tools/fetch_assets.py:9).

Uniform replacement: the Ground node API (group "ground_provider", ground.gd:186):
`height_at` (loaded surface, :269), `base_height_at` (analytic, :244), `query_height`
(edit-aware topmost, :1944), `raycast` (3D, :1949), `is_ready_at`/`wait_until_ready` gates
(:1562/:1598). Physics-ray consumers (combat, sight) stay on physics (validation.md §2).
Units: metres, logical coordinates (ground.gd:11-14). Main thread only.

| Team (real lines) | Files: lines | Use → replacement |
|---|---|---|
| world/core (34+9+1) | world.gd:12, loot.gd:2, dressing.gd:20, main.tscn:1, run_tests.gd:9 | ±64 m valley build (128×128 set_height, collision_mode, textures, ruin sink get_height :219) → rebuild on Ground, walls go; loot heights → height_at; dressing sand_drifts/paint_ground/bake_contact_shade/dress_ruin/scatter writes → heights via ground API, writes → block layer (ids 0-3, data/world_gen/blocks.json) or shader (§2.10); Terrain3D node → Ground node; harness → ground API (lead-owned) |
| enemies (15+22) | spawner.gd:7, navigation.gd:2, enemy.gd:2, quest_spawner.gd:4, test_enemies.gd:17, test_world_gen_nav.gd:5 | beast/quest placement heights → height_at + is_ready_at gate (§7.7 fall-through); Recast bake grid + ruin faces → ground-API height grid, per-tile re-bake after edits (2.94 ms/tile); drop snap; tests |
| map (20+16) | map_art.gd:4, map_ui.gd:1, fast_travel.gd:3, waypoint_beacon.gd:4, spirit_sense.gd:4, array_travel.gd:4, test_map_poi:3, test_map_sense:7, test_map_icons:2, test_map_flight:4 | minimap art from colour map + 1 m height grid → re-bake from height_at/base_height_at + new paint system (§2.10); placement/marker heights → height_at; tests |
| story (14+9+4) | story.gd:10, cinematics.gd:4, test_story_dialogue:3, test_story_barks:6, story_playtest.gd:4 | quest/NPC site grounding (_ground_y/_ground_ok/placement/place_npc) → height_at + anchored site ids (§5); camera/actor grounding → height_at/raycast; harness |
| gameplay (21+22) | salvage_cache.gd:4, breakthrough.gd:3, progression.gd:3, economy.gd:3, herbs.gd:4, encounters.gd:4, test_gameplay_encounters:11, test_gameplay_economy:2, test_knees:3, test_hud:3, test_ui:3 | placement heights → height_at (+ ready gate for herbs/encounters); tests |
| graphics (36+12) | scenery.gd:13, ground_paint.gd:7, rain.gd:12, sect_temple.gd:4, test_graphics_terrain:6, test_graphics_biome:3, test_graphics_rain:2, test_graphics_temple:1 | spring/grove/boulder/fern/grass placement + one set_height write (:418) → ground API, write → block edit; control-layer painting → block layer/shader (§2.10); wet-layer Terrain3DTextureAsset → shader parameter on the Ground material, heights via ground API; temple placement → height_at; tests |
| character (8+10) | sword_flight.gd:5, seal.gd:3, test_flight.gd:7, test_wall.gd:3 | flight ground/ceiling (already prefers "ground_provider", :55) + hardcoded WALL_LIMIT/CEILING → ground API + set_bounds() (§7.8); seal placement → height_at; tests |
| backend (3+4) | game_state.gd:3, test_backend.gd:4 | respawn/ground position → height_at; save split §4/B1; tests |

No Terrain3D use: weapons, audio; UI has none (title_screen.gd:14 is credits text). The
five tests/test_world_gen_*.gd files have 0 matches — already on the ground API.
Arithmetic: scripts 34+15+20+14+21+36+8+3 = 151; tools 19 (world_gen_nav.gd:7,
story_playtest.gd:4, item_shots.gd:2, npc_shots.gd:3, bark_shots.gd:3); tests 104; scene 1.
151+19+104+1 = **275** ✓; 275+35+12+4 = **326** = rg count ✓.

## 4. Ordered tasks by team (AC-3)

System → team: current valley (world), ruins (world), quests (story + world registry), map
& minimap (map + backend fog), fast travel (map), saves (backend + world), spawns (enemies
+ gameplay/world loot), navigation (enemies + world tile re-bake), flight (character).

Phase 0 — gates (world core): **W0.** Answer validation.md §9 (A* convention, is_ready_at
contract, bounds owner, roof id); blocks spawn waits, N1, F1. **W1.** Expose the Ground
node: world.gd creates Ground, configure(seed, slot) before add_child (ground.gd:23),
follow_target(player) (:1517); document API units/thread/readiness; blocks everything below.

Phase 1 — valley + saves (parallel): **W2 (world).** Anchor the original valley at the
origin so existing saves stay valid — height noise seed 1337, ruin layout seed 1337,
scenery 7100, enemies 71239 (validation.md §8.2) — or add a position remap on
world-version change (backend); Ruin%02d StaticBody3D Rect2 footprints stay, heights via
ground API, dressing writes → block layer (§2.10); decision needed: anchor vs remap.
**B1 (backend).** Split saves: world edits = per-slot SQLite + meta (ground.gd:31,
:418-425; schema/generator/seed mismatch refuses the slot, :433-472); GameState keeps
pack/vitals/position/yaw/killed/taken/explored (CONTRACT.md); await save_edits() before
quit (async bool, ground.gd:1983); world-version bump migrates or invalidates edits
explicitly (validation.md §8.4).

Phase 2 — consumer migration (parallel, one hook per team): **E1 (enemies)**
spawner/navigation/enemy/quest_spawner → ground API + ready gates; **G1 (gameplay)** the
six files above → height_at, herbs/encounters gated on readiness; **S1 (story)**
story/cinematics → ground API, site data → anchored site ids (§5); **M1 (map)** the six
files above → ground API, re-derive explored fog for the new extent (§2.9), map_travel
positions → seeded anchors (§5); **C1 (character)** sword_flight set_bounds() + ground API,
seal → height_at; **P1 (graphics)** scenery/ground_paint/rain/sect_temple → ground API /
block layer / shader; **R1 (world)** loot.gd → height_at, world.gd valley rebuild last (it
is the migration).

Phase 3 — dependent systems: **N1 (enemies + world)** tiled Recast per-tile refresh after
edits, 2.5 m padding, ~60-frame wait after adding regions (§4 rule); gate: beast routes
over edited terrain (tests/test_world_gen_voxel_nav.gd). **F1 (character)** world-aware
flight bounds; gate: 3 km fly leg via set_bounds() only (§7.8). **Q1 (story + world)**
story sites on seeded anchors (§5), world core exposes the deterministic site registry
(§5.1). **T1 (map)** fast travel on seeded spirit arrays, attune/region radii from
data/map_travel.json (2.4 / 22.0 m).

Phase 4 — merge gates: seed/persist/precision green (already green on the prototype, §4),
headless 3 km walk/fly, manager-run windowed shots, perf +1.5 ms.
Dependencies: W0→W1→{W2,B1}→{E1,G1,S1,M1,C1,P1,R1}→{N1,F1,Q1,T1}→Phase 4.

## 5. Seeded story sites in an infinite world (AC-4)

1. **Deterministic anchors.** The site table derives from world_seed alone, never
   hand-placed coordinates. The pattern is already in ground.gd: feature builders seed a
   RandomNumberGenerator with world_seed + constant (rock clusters +950 :960, groves +960
   :1081, pines +965 :1154, karst +970 :1217) and reject/resample with attempt caps
   (:870, :1166). Sites: rng seeded world_seed + SITE_SALT + i; sample polar (azimuth,
   radius band) → logical (x, z); validate with base_normal_at/base_height_at slope windows
   (rock clusters 12-55°, :970; pines ≥6°, :1174); site id "site_<type>_<i>", stable across
   runs and saves. Same seed → same table (gate: tests/test_world_gen_seed.gd, 18/18
   bit-exact, validation.md §4).
2. **Distances from spawn.** The spawn basin is flat: SPAWN_FLAT_INNER 40 m /
   SPAWN_FLAT_OUTER 95 m blend (ground.gd:105-106) — no sites inside it. Bands: first
   sites 120-250 m (minutes on foot), mid 400-900 m, far 1600 m+; fast-travel arrays on
   fixed bands so they are reachable on foot or flight. Today's four arrays are hand-placed
   within ±32 m of spawn (data/map_travel.json:4-7) and must move for the infinite world.
3. **Flattening terrain under a site.** Prefer generator-baked flattening: add a per-anchor
   smoothstep flat-mask term to _make_generator (ground.gd:329) so the SDF itself flattens
   around each anchor — seed-deterministic, works at any distance, no per-save edit; it
   requires a GENERATOR_ID bump (ground.gd:35), which refuses old slots (:447-449), i.e. a
   world-version migration (B1). Fallback for player-shaped ground: dig/raise on approach
   inside the LOD0 fence (smooth 32 m / blocky 64 m, §2.1), persisted via save_edits()
   (round-trip measured, validation.md §4).
4. **Player edits near sites.** Edit keys are logical block coordinates and never move
   anchors (ground.gd:11-14, :1470-1472). dig/raise/place_block fail beyond LOD0 (§2.1), so
   site interiors are built once as block-layer structures (exact ids 0-3,
   data/world_gen/blocks.json) or StaticBody3D as today. height_at/query_height are
   topmost-only (§2.6): entrances/interiors validated with raycast (ground.gd:1949) and
   physical standing, never a height query. Nav regions re-bake per tile after edits (N1;
   2.94 ms/tile measured).
5. **Saves.** World edits live in user://world_gen/<slot>_<layer>.sqlite + <slot>_meta.json
   {schema 1, generator, world_seed}; a mismatched seed/generator/schema refuses the slot
   (ground.gd:34-35, :433-472). GameState keeps position/yaw/killed/taken/explored/quest
   progress (CONTRACT.md); quest/site state keyed by the deterministic site id, so a reload
   re-derives the same world and the same sites. The quit path awaits save_edits()
   (ground.gd:1983); the 172 km edit round-trip through SQLite is measured (§4).

## 6. Sources (AC-5)

- data/world_gen/validation.md — every §-cited number (evidence, probe catalog, §7 risks,
  §8 draft, §9 questions). scripts/world_gen/ground.gd — line-cited constants/functions
  (read-only; another agent is editing it now). CONTRACT.md — teams, interfaces, explored
  fog, perf gate. data/map_travel.json — arrays/positions/radii.
  data/world_gen/blocks.json — ids 0-3.
- Inventory command: `grep -rnE "Terrain3D|terrain\.data|get_height" scripts tools tests
  scenes` → 326 lines (rg pattern; rg not installed in this shell).

Not done / for the manager: §2.10 paint-replacement design; §9 questions open with core;
W2 needs the anchor-vs-remap decision.