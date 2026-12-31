# World milestone 1 — validation evidence, probe catalog and migration draft (round 2, against the real core API)

> Round 2 note: `ground.height_at` now returns the actual loaded surface (same as
> `query_height`), and `ground.base_height_at` is the analytic base noise height. The
> transform probe checks `base_height_at` for the absolute-coordinate invariant and
> `height_at == query_height` for the loaded-surface contract.

Owner: world-validation agent (branch `world-validation`).
Scope owned: `tests/test_world_gen*.gd`, `tools/world_gen_*.gd`, `scripts/world_gen/navigation_probe.gd`, this file, `REPORT.md`.
Core files (`scripts/world_gen/ground.gd`, `prototype.gd`, `selftest.gd`, `scenes/world_gen/prototype.tscn`, `data/world_gen/blocks.json`, cherry-pick 6cd1215) are reference-only and were NOT edited.

## 1. Status

- Core snapshot is in the branch. Core's own `scripts/world_gen/selftest.gd`: 42/42 PASS (exit 0).
- Baseline regression after the restart, all fresh logs: `tests/run_tests.gd` + all 60 `tests/test_*.gd` = **61/61 suites, 0 failures**; `tools/story_playtest.gd` = 84 steps, 0 failures. (Count reconciliation: the integrate merge message "61/61 suites" = run_tests.gd + 60 test files; my round-1 "63" was a miscount of two.)
- My four test files and six tools all run and pass (exit 0) headless; the windowed probes (full walk/fly, shots) are manager-run — commands in §5. A headless smoke mode exists for the walk tool.
- Exit-code convention everywhere: **0** all checks ran and passed, **1** a check failed, **2** blocked (core missing / verify-before-build). Blocked runs print `NOT RUN:` lines; nothing unrun is claimed as tested.

## 2. Terrain3D consumers, mapped by owning team

Found with `rg` (graphify does not parse GDScript). Migration means each row's team swaps its query for the ground API — one small hook per team, per CONTRACT.

| File (owner) | Use of Terrain3D |
|---|---|
| `scripts/world.gd` (world/core) | Builds the ±64 m valley: 128×128 `set_height` from FastNoiseLite, textures, `collision_mode`, `clipmap_target`/`collision_target`, ruin layout sink (`data.get_height`). |
| `scripts/loot.gd` (world/core) | `spawn(world, terrain, rects)` — loot placement heights. |
| `scripts/dressing.gd` (world/core) | `sand_drifts`, `paint_ground`, `bake_contact_shade`, `dress_ruin`, `scatter` — height + colour/control writes. |
| `scripts/enemies/spawner.gd` (enemies) | `spawn(world, terrain, rects)` — beast placement heights. |
| `scripts/enemies/navigation.gd` (enemies) | `EnemyNavigation.build` — Recast bake from `data.get_height` 2 m grid + ruin box faces + projected obstructions; `route()` via `map_get_path`. |
| `scripts/enemies/enemy.gd` (enemies) | line 1048: drops snap to `data.get_height`. |
| `scripts/map/map_art.gd` (map) | `bake_terrain` — minimap art from the colour map + 1 m height grid. |
| `scripts/map/map_ui.gd`, `fast_travel.gd`, `waypoint_beacon.gd`, `spirit_sense.gd`, `array_travel.gd` (map) | Player/world placement and marker heights via `get_height`. |
| `scripts/story/story.gd` (story) | `_ground_y`, `_ground_ok`, `placement`, `place_npc` — quest/NPC sites on terrain height, ruin-rect aware. |
| `scripts/story/cinematics.gd` (story) | Camera/actor grounding on terrain. |
| `scripts/gameplay/salvage_cache.gd`, `breakthrough.gd`, `progression.gd`, `economy.gd`, `herbs.gd`, `encounters.gd` (gameplay) | Placement heights (`get_height`) for caches, breakthrough circles, economies, herb spawns, encounter sites. |
| `scripts/graphics/scenery.gd` (graphics) | `_ground(terrain, p)` for springs, groves, boulders, ferns, grass; SEED 7100. |
| `scripts/graphics/ground_paint.gd` (graphics) | Control-layer painting; scar ring (centre (110,40), r=150). |
| `scripts/graphics/rain.gd` (graphics) | `Terrain3DTextureAsset` handling for wet layers. |
| `scripts/graphics/sect_temple.gd` (graphics) | Temple placement on terrain. |
| `scripts/character/sword_flight.gd` (character) | Flight ceiling/ground via `data.get_height`; **also hardcodes WALL_LIMIT 59.5 / CEILING 25.0 (§7.8)**. |
| `scripts/character/seal.gd` (character) | Seal placement heights. |
| `scripts/backend/game_state.gd` (backend) | line 192: respawn/ground position from `data.get_height`; saves player position. |
| `scripts/ui/menus/title_screen.gd`, `tests/test_release.gd` (UI/release) | Credits text only — no data dependency. |

Every height consumer is a `terrain.data.get_height(Vector3)` call; the ground API covers them 1:1 (`height_at` = analytic base, `query_height` = edit-aware actual surface). Physics-ray consumers (combat, sight) stay on physics. Note: `query_height` returns the TOPMOST surface — for enclosed edits (tunnels) the interior is invisible from above by design (§7.6).

## 3. Installed Voxel Tools — verified API (ClassDB dump + binary strings + measured behaviour)

From `tools/world_gen_nav.gd -- apiprobe` (ClassDB) and the GDExtension binary:

- `VoxelAStarGrid3D` **extends RefCounted** (not a Node — never `add_child`/`queue_free` it). Methods: `set_terrain(terrain: VoxelTerrain)`, `set_region(box: AABB)`, `get_region()`, `find_path(from_position: Vector3i, to_position: Vector3i)`, `find_path_async(...)`, `is_running_async()`, `debug_get_visited_positions()`; signal `async_search_completed`. No `terrain`/`path` properties exist.
- `VoxelAStarGrid3DTask` is NOT a registered class (C++ `IThreadedTask` behind `find_path_async`).
- `set_terrain` is bound to `VoxelTerrain` (binary `MethodBindT<VoxelTerrain>`); `VoxelLodTerrain` (the smooth SDF layer) is never passed — direct SDF coverage is **unsupported by API**, recorded as evidence, not attempted.
- Measured: `find_path` on the air-only default block layer **crashes the engine** (FATAL `dynamic_bitset.h:38 "i < _size"`; variants region_first/terrain_first/async — cited, not repeated in tests). With a placed block carpet (240 cells) the query completes: `find_path` returns an Array; in every attempt so far it returned **no path** (98-176 cells visited, 0.17-0.37 ms). The walkable-cell coordinate convention is UNRESOLVED — flagged to core/manager (§9).
- No voxel navmesh class of any kind exists (`VoxelNavMesh`/`VoxelNavigation` absent). Navigation = tiled Recast (§4) or A* if its convention is ever resolved.
- Registered and used by core: `VoxelTerrain`, `VoxelLodTerrain`, `VoxelViewer`, `VoxelInstancer` (+`debug_get_instance_counts`), `VoxelMesherTransvoxel`, `VoxelMesherBlocky`, `VoxelBlockyLibrary`, `VoxelBlockyTypeLibrary`, `VoxelStreamSQLite`, `VoxelGeneratorNoise2D`, `VoxelGeneratorGraph`, `VoxelTool`, `ZN_FastNoiseLite`. `FastNoise2` is NOT registered.
- Ground API (measured, `ground.gd`): `configure(seed, slot)` before `_ready`; `world_seed`/`slot` properties; `smooth_terrain`/`block_terrain`/`instancer`; `base_height_at`/`base_normal_at` (immutable analytic base noise), `height_at`/`normal_at` (actual loaded surface), `query_surface`/`query_height` (edit-aware, topmost), `raycast` (physics, source-tagged smooth/block), `is_ready_at` (mesh + data block + collision ray — note it can pass via the smooth layer while block collision still lags, §7.7), `dig`/`raise` (bool, LOD0-only, `is_area_editable` gated), `place_block`/`remove_block`/`block_at` (exact ids from `data/world_gen/blocks.json`: 0 air, 1 pale_timber, 2 mist_stone, 3 slate_roof_tile), `save_edits()` (async bool, awaits `VoxelSaveCompletionTracker`, flushes SQLite), `smooth_db_path`/`blocks_db_path` (`user://world_gen/<slot>_<layer>.sqlite`), `set_viewer_position`/`follow_target`, `COORD_FORMAT = X19_Y19_Z19_L7` (±262144 cells = ±262 km).

## 4. Measured navigation evidence (headless, fresh logs)

**Current world (`tests/test_world_gen_nav.gd`, exit 0):** the game's EnemyNavigation Recast map (955 polys, ~50 ms bake); a real spawned beast 24.0 m away routes to the player (14 points); query latency avg 0.021 ms / p95 0.065 ms / worst 0.065 ms (10 calls); route validity 0 unsupported / 0 inside ruins / max climb 0.48 m / endpoint 0.35 m; after `take_hit` the beast entered alert→chase and physically closed 11.37 m over 240 physics frames (worst ground offset 0.15 m).

**Dual voxel world (`tests/test_world_gen_voxel_nav.gd`, exit 0, 24 checks):**
- Volumetric column sampling (rays continue below every hit; wall rays relative to each floor — not absolute y): 10020 floor / 6 ceiling / 460 wall hits, 6 misses over 16 padded tiles.
- Tiled Recast: 16 tiles, 1259 polygons, 26.0 ms total bake.
- Tile-local routes reach their flat goals: endpoint gaps 0.20-0.25 m, valid at agent-width segment spacing.
- Tile seams: with 2.5 m sampling padding, boundary routes DO connect (boundary probes: 50 points, endpoint gaps 0.13-0.96 m; z-boundary 12 points, 0.21 m). Two cross-tile goals remained unreachable in some runs (2-point routes, recorded with gaps) — terrain/topography, recorded not required.
- Region sync timing is real: routes queried 4 frames after adding 16 regions returned garbage (goal gaps 18-30 m); after 60 frames the same queries gave 0.20-0.27 m gaps. **Migration rule: wait ~1 s (60 physics frames) after adding nav regions before querying.**
- Real beast instantiated by the test from the enemies team's scripts (`dust_reaver`, raider faction — `rust_hound` is a beast faction that flees/behaves differently; the test prefers a raider): route 8-13 points, valid; hit → alert(15)→chase(225) states; physically closed 3.91-5.03 m over 240 frames (worst ground offset 0.07 m). NOTE: the beast falls through the world if spawned before its local collision exists — the test now awaits `is_ready_at` at the beast's position first (a real finding for spawn code).
- Blocky platform (3×3, exact id 1): raycast source "block" at the platform top — the block layer is part of the sampled world.
- Enclosed tunnel: dig probe measured effective radius 1.50 m (requested 1.5); corridor + shaft dug; ceiling intact above the axis, floor below, headroom 3.0 m. Recast route into the enclosed tunnel: recorded — Recast is a 2.5D heightfield per region, multi-level connectivity needs per-level regions (§7.5).
- Wall: 3 cells placed (exact id 3); **block collision became raycast-visible after ~10 frames (160 ms)** — `is_ready_at` had already passed via the smooth layer before that; the re-baked route does not cross the wall.
- A*: grid instantiates against `VoxelTerrain` (RefCounted); smooth layer never passed (recorded); populated-grid query completes with an Array result, no path found — coverage evidence, not a required pass.

**Tiled Recast on the current world (`tools/world_gen_nav.gd -- tiles`, exit 0):** full 4×4 bake 46.8 ms / 990 polys / per-tile avg 1.84 ms worst 2.48 ms; 5×5 m +5 m hill edit: that tile re-baked in 2.94 ms, edit→queryable 106.9 ms, the route stopped crossing the hill (baseline route verified found first; an empty after-route would only be accepted when the hill is physically present).

**First-LOD edit limit (`tools/world_gen_edits.gd`, exit 0):** viewer stationary at spawn; dig at 2/4/8/16/32 m returned true and `query_height` dropped 1.5 m each; at 64/128/256 m dig returned false. place_block round-trip (exact id) worked to 64 m, failed at 128 m. **Limits: smooth 32 m, blocky 64 m** around the viewer (LOD0 editable area / block view distance).

**Precision (`tests/test_world_gen_precision.gd`, exit 0, 28 checks):** float32 spacing 0.98/3.91/15.63 mm at 10/50/200 km; 200 km fits int32 voxel coords at 0.25 m voxels; core uses X19 wide format; viewer streamed to 10/50/200 km — ready in 8-10 frames each, `query_surface` source smooth, `height_at` matches `query_height`, physics raycast source smooth, player (labelled teleport) landed on the terrain (y within 0.01-0.02 m of surface); transform probe: `base_height_at` ignores a 1000 m node move (analytic, absolute coordinates) while physics collision follows the node — **origin shift is not supported by design and must not be used**; 172 km edit round-trip: dig 8.06→6.05 + block id 1 survived `save_edits()` + fresh instance through SQLite.

**Seed determinism (`tests/test_world_gen_seed.gd`, exit 0 in all three modes):** same seed 1337, fresh instances: 18/18 fixed coordinates (spawn basin + mid-distance slopes) bit-exact on `query_surface` height (source smooth — real generated SDF, 18/18 found), `normal_at` and `height_at` (worst mismatch 0.000000 m); different seed 4242 diverges at 6/18 slope coordinates; `configure` sets `world_seed`/`slot` before `_ready`; ready-at-add_child false, ready after ~12 frames; dig lowers `query_height` at the SAME coordinate (11.70→9.70); exact-id block round-trip; unknown id rejected; awaited `save_edits()` true; both SQLite files exist; fresh instance (same slot) keeps block id 1 and the dig (9.70); fresh PROCESS (build/verify modes, unique isolated slot) keeps both.

**Composition (`tests/test_world_gen_composition.gd`, exit 0):** large rocks within 30 m of spawn 0 (budget <= 10), 8 rock clusters of 5-9 rocks on 12-55 degree slopes/ledges outside the flat meadow; grass 3178 within 30 m (1.12 per m2), continuous 2 m cover, 0.31-0.51 m tall, dominant over ferns/weeds/shrubs; ferns in noise patches (78/112 5 m cells, max 7 per cell); 5 bamboo groves (15-19 stalks each, 6.8-12.5 m tall) within 130 m; 72 pines on mid-distance slopes; 10 karst peaks (100-169 m tall, base_radius/height 0.14-0.22, rock-textured karst stone material), 6 in the start view cone within 200 m. Foliage/look visuals are manager-run in 1080p; geometry/composition numbers above are from the built nodes, not a visual claim.

**Persistence across quit/reload (`tools/world_gen_persist.gd`, build+verify exit 0):** enclosed tunnel (ceiling 1.0 m thick, floor, headroom 4.0 m — player physically walked into the shaft and stood, y 10.07 vs surface 13.30); 5×5 hut with integer cells (45 wall + 25 roof cells, exact ids verified by `block_at`; roof top = integer 11); player flew (real sword flight) and stood on the actual roof (y 11.00, ray source block); walked 1000 m away and back (physical, capped, 5.9 m from the hut on return); awaited `save_edits()`; fresh process verified: shaft 3.92 m deep (SDF dig persisted), exact wall/roof block ids, tunnel standable + enclosed, roof standable.

**Walk/fly (`tools/world_gen_walk.gd`):** headless smoke mode passes (walk leg 119.9 m physical in 19 s with two deliberate smoke obstacles: a 1.3 m ledge handled by jump/mantle and a 2.6 m wall handled by sidestep, 2 detours counted, 0 falls/holes/voids; flight mounts, `SwordFlight.active` asserted, 119.9 m in 7 s; bounds printed from the flight node: wall_limit=inf, ceiling=inf, ground_provider=Ground — the prototype calls `set_bounds()`). Full 3 km legs also pass headless: **walk** 3000.1 m straight-line in 425 s (route 3230 m over <=41 degree slopes with AStarGrid2D, 9 jump/mantle/sidestep detours, 0 falls/holes/voids/stuck/teleports/deaths); **fly** 3000.1 m in 437 s (boost 20 s, glide, lands, then on-foot route with detours; 0 teleports/deaths, min altitude offset -0.83 m). The 650 s stall at (-1.9, 26.3, -1199.8) was diagnosed as a legitimate steep terrain flank (analytic base 26.17 m, normal.y 0.76 = 40.5 degrees there, 43-59 degree band nearby; no collision seam), not a ground defect; the probe now acts like a player (jump/mantle, then sidestep and continue, counting detours) and steers over the walkable terrain route. Full 1080p windowed legs are manager-run.

**Foliage/fog (`tools/world_gen_shots.gd`):** VoxelInstancer instance counts {grass: 322, fern: 142} at the spawn viewer; foliage meshes are existing Poly Haven assets (`grass_medium_01_1k.gltf`, `fern_02_1k.gltf` — `ResourceLoader.exists` true); prototype fog enabled (density 0.0045, height 12.0). PNG views need a window (manager-run); the headless run verifies the code path and prints this evidence.

## 5. Probe catalog and manager commands

Windowed probes are manager-run only; this agent ran headless (including smoke modes). All are bounded by internal timers.

| Probe | Command | Status |
|---|---|---|
| Beast route, current world | `godot --headless --path . --script res://tests/test_world_gen_nav.gd` | RAN, exit 0 |
| Voxel-world nav (24 checks) | `godot --headless --path . --script res://tests/test_world_gen_voxel_nav.gd` | RAN, exit 0 |
| Seed determinism (in-process) | `godot --headless --path . --script res://tests/test_world_gen_seed.gd` | RAN, exit 0 |
| Seed persistence (cross-process) | `... -- build` then `... -- verify` (fresh process) | RAN, both exit 0 |
| Precision + distance + transform | `godot --headless --path . --script res://tests/test_world_gen_precision.gd` | RAN, exit 0 (26 checks) |
| Tiled Recast, current world | `godot --headless --path . --script res://tools/world_gen_nav.gd -- tiles` | RAN, exit 0 |
| Voxel A* discovery | `godot --headless --path . --script res://tools/world_gen_nav.gd -- voxel slab` | RAN, exit 0 (default variant; region_first/terrain_first/async CRASH — cited, do not run) |
| Installed API audit | `godot --headless --path . --script res://tools/world_gen_nav.gd -- apiprobe` | RAN, exit 0 |
| First-LOD edit limit | `godot --headless --path . --script res://tools/world_gen_edits.gd` | RAN, exit 0 |
| Edit persistence build | `godot --path . --script res://tools/world_gen_persist.gd -- build` | RAN headless, exit 0 (window recommended for the visuals) |
| Edit persistence verify | `godot --path . --script res://tools/world_gen_persist.gd -- verify` | RAN headless, exit 0 |
| Walk/fly smoke (canary) | `godot --headless --path . --script res://tools/world_gen_walk.gd -- smoke` | RAN, exit 0 |
| 3 km walk + fly (1080p) | `godot --path . --script res://tools/world_gen_walk.gd -- [walk\|fly\|both] [minutes=15] [out_json]` | headless walk and fly both pass (3000.1 m each); manager-run windowed |
| Foliage/fog shots (1080p) | `godot --path . --script res://tools/world_gen_shots.gd -- <out_dir> [label]` | manager-run (headless run verified the code path) |
| Core selftest | `godot --headless --path . --script res://scripts/world_gen/selftest.gd` | RAN, 42/42 |

Shared evidence code: `scripts/world_gen/navigation_probe.gd` (`WorldGenNavigationProbe`): core detection, ground-API duck typing, ready-waiting, volumetric ray sampling (floors/ceilings/walls relative to each floor), Recast bake, timed path queries, agent-width segment route validation, RefCounted A* wiring with region readback, memory/hardware/spacing reports, beast instantiation from the enemies team's scripts.

## 6. Measurement rules baked into the probes

- **Physical vs teleport:** walk/fly/persist legs press input actions and never write positions during a leg; >2 m single-frame jumps are counted as teleports (catches backend respawns). Setup teleports (leg starts, shot views, distance measurements) are printed on every line. Flight legs assert the mount (`SwordFlight.active`) — an unmounted leg fails, never fabricates flight.
- **Collision readiness vs data readiness:** `is_ready_at` is polled separately; measured: it can pass via the smooth layer while block collision lags ~160 ms — probes poll the effect (raycast/standing), not just the flag.
- **Absolute worst vs percentile:** latency/frame reports carry avg, p95, p99, worst + sample count + 300-frame warmup; walk results (full frame series, memory series, event lists) are persisted to JSON.
- **No synthetic results:** blocked runs exit 2 with `NOT RUN:`; caps are never scored as success; empty routes only pass when physically backed; a runtime error that aborts a mode fails the run (completion markers), never a silent 0-failure.

## 7. Risks and limitations (all measured unless stated)

1. **First-LOD edit limit: smooth 32 m, blocky 64 m** around the viewer (dig/place_block return false beyond). Player edits are necessarily local; the UI must not promise far-away editing. (§4)
2. **SQLite wide coordinates: fine.** X19 format (±262 km); a 172 km dig + block survived save/reload through SQLite. int32 range is a non-issue; float32 spacing at 200 km is 1.6 cm (rendering concern, not navigation). (§4)
3. **Origin shift: not supported by design.** `base_height_at` is analytic and ignores node transforms; physics collision follows the node — moving it desynchronises logical queries from collision. The transform probe measures exactly this (and `height_at` is the actual loaded surface). Coordinates must stay absolute (core's documented invariant). (§4)
4. **VoxelAStarGrid3D is not usable for navigation on this architecture yet:** air-only grid crashes the engine (bitset assertion); populated grid returns no path under the tried conventions (walkable-cell semantics unresolved). Direct SDF coverage is unsupported by the API binding. Tiled Recast over collision is the working navigation. (§3, §4)
5. **Recast is 2.5D per region:** enclosed tunnels/caves need per-level regions or another mechanism; the route-into-tunnel probe records this. Tile seams connect with 2.5 m sampling padding; region sync needs ~60 frames before queries. (§4)
6. **`query_height` returns the topmost surface** — enclosed edits are invisible from above by design; persistence checks must probe the opening (shaft depth) or the physical interior. (§4)
7. **`is_ready_at` can pass via the smooth layer** while block collision lags (~160 ms measured) — spawn/placement code must wait for the effect it needs. Beast spawn code that doesn't wait drops beasts through the world (measured). (§4)
8. **The flight script's default bounds are the current valley's box:** `sword_flight.gd` DEFAULT WALL_LIMIT 59.5 / CEILING 25.0; the voxel prototype clears them by calling `set_bounds()` (bounds printed by the walk probe: wall=inf, ceiling=inf), so 3 km flight works there. Any other world using the flight must call `set_bounds()` too. (§4)
9. **Walk terrain:** 3 km walking is physically possible (5 m/s sprint-walk, ~10 min) but straight-line walking can be blocked by steep terrain — the walk tool reports stuck events and honest distances instead of steering around them.

## 8. Migration plan draft (proposal only — no other-team edits)

1. **Query surface.** Every `terrain.data.get_height` consumer (§2) swaps to the ground API behind `Game`-style accessors: `query_height` where the edit-aware surface is wanted, `height_at` for base/noise queries, `is_ready_at` to gate placement (NPCs, loot, herbs spawn only where collision is ready). Physics-ray consumers stay on physics. One hook per team.
2. **Anchored original valley.** Reproduce the current valley footprint at the origin (height noise seed 1337, dune params, ruin layout seed 1337, scenery 7100, enemies 71239) so existing saves (player position, yaw, taken loot, killed beasts) stay valid — or add a position remap on world-version change in the backend.
3. **Seeded stable story sites.** Ruins, temples, the 4 spirit-array fast travels (`data/map_travel.json`), landmarks, quest sites and spawn tables come from the world seed, not hand-placed coordinates. Acceptance gate: `tests/test_world_gen_seed.gd` (same seed bit-exact 12/12, different seed diverges).
4. **Identity and versioning.** World edits live in per-slot SQLite stores (`user://world_gen/<slot>_<layer>.sqlite`), separate from `user://saves/<slot>.json` (backend SAVE_VERSION 3). A world-version bump migrates or invalidates edits explicitly. Edit stores are per-slot isolated (the persist tool uses unique slots; verified cross-process).
5. **Persistence split.** `save_edits()` (async bool — always await) owns terrain/block edits; `GameState` keeps pack/vitals/position/killed/taken/explored. The 64×64 explored fog grid is tied to the ±64 m map — the map team must re-derive it for the new extent (their file; flagged only).
6. **Seams.** Smooth↔blocky seams: blocky structures sit on smooth ground — covered by the persist probes (roof/tunnel standable, exact ids). Chunk/LOD seams inside VoxelLodTerrain: Transvoxel handles smooth seams; the walk probe's fall/hole counters are the acceptance gate over 3 km. Nav seams: 2.5 m tile padding + ~60-frame sync wait (measured).
7. **Navigation.** Enemies keep the EnemyNavigation pattern, baked per tile with padding, refreshed per tile after edits (~2-3 ms/tile measured, edit→queryable ~107 ms). VoxelAStarGrid3D stays out until its walkable-cell convention is resolved by core (§9). Beast routes over edited terrain + building collision are the acceptance gate (`tests/test_world_gen_voxel_nav.gd`).
8. **Caves/tunnels.** `query_height` is single-valued; tunnel interiors need physics rays or per-level nav regions. Acceptance gate: the persist tool's enclosed-tunnel proofs (ceiling/floor/headroom rays + physical standing).
9. **Character-system bounds.** WALL_LIMIT/CEILING (and any similar hardcoded valley box) must become world-aware before long-distance flight/travel works — character team's file; this plan flags it with the measured numbers (§7.8).
10. **Order of work.** Core interface questions (§9) answered → seed/persist/precision gates green (they are, on the prototype) → windowed walk/shots run by the manager → migrate consumers team by team (§2 order: world/core first, then placement teams, map/backend last).

## 9. Questions for the manager / core team

1. **VoxelAStarGrid3D walkable-cell convention:** with a populated block grid, `find_path(Vector3i, Vector3i)` returns no path (98-176 visited). What cell/region semantics does the grid expect (empty-above-solid? solid-as-walkable? region units)? And is the air-only-grid crash (bitset assertion) a known bug to report upstream?
2. **`is_ready_at` semantics:** it passes when the smooth layer is ready even if block collision lags (~160 ms measured). Should it require both layers' collision, or is "effect-polling" the intended contract for callers?
3. **Character bounds:** who owns making WALL_LIMIT/CEILING (and any valley-box logic) world-aware — character team amendment, or a new task? The 3 km flight leg is blocked on it.
4. **Origin shift:** confirmed unsupported by design (transform probe). If any system ever needs far coordinates rendered, it must use absolute coordinates + viewer streaming (measured working to 200 km), not node offsets. Closing unless the manager wants otherwise.
5. **Block ids:** `data/world_gen/blocks.json` has 1-3; the persist tool uses id+1 for roofs (falls back to the same id at the top). Confirm the intended roof material or add one.
