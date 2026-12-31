# Story 006 — first-pass review of the voxel prototype code

Scope (read-only): scripts/world_gen/{ground.gd, prototype.gd, ground_terrain.gdshader,
voxel_foliage.gdshader}. Evidence: code reading plus one headless probe on a fresh scratch
slot (tool identity, surface gap, 1 km streaming, pending-edit drain); no suite run.

## Findings, severity order

### H1. F9 "save + reload" drops edits made while the save runs
prototype.gd:298-320 (_save_ui). save_edits() snapshots _edit_serial at start (ground.gd:
1989) and may run up to 1800 frames; input stays live (_unhandled_input only checks
_started, 209-211). Edits during the save are after the snapshot; reload_current_scene()
(310-311) is not a close request, so _close_with_save never fires and they die with the
scene. Repro: F9, dig during "saving edits...". The close-save await (326-338) likewise.

### H2. Smooth edits recreate/free the voxel tool per edit, against the file's own invariant
ground.gd: dig 1794, raise 1809, _replay_smooth_edit 1726 each call
smooth_terrain.get_voxel_tool() fresh, which the probe confirms returns a new object every
call. The comment at 570-572 requires one persistent tool per layer: recreating/freeing a
VoxelToolLodTerrain around an edit "can stall the post-edit mesh/collision update
(measured in tests)". Block edits correctly use the persistent block_tool() (631,
1679-1684, 1820-1850). Every dig/raise frees a tool while its mesh/collision task is in
flight — the stall the SMOOTH_REPLAY_* fence (113-119) papers over; fix: use smooth_tool().

### H3. Meta/DB integrity: saves can mix across seeds and vanish silently
ground.gd:433-472 validates only the meta file; nothing checks the SQLite DBs (418-425).
Meta missing + DBs present -> a fresh meta is written with the current world_seed and old
edited blocks load into a different-seed world (mixed save). DBs missing + meta present ->
accepted with no warning; the world regenerates and every edit is silently lost. Repro:
place a block, F8, delete <slot>_meta.json, restart with a different seed -> the old block
sits on new terrain. Also _safe_slot() (409-416) collapses different slot names onto one
meta+DB path, so two slots can share one save.

### M1. Rocks, boulders, dead trees and karst peaks have no collision
All FOLIAGE instancer items set collision_distance = 0.0 (ground.gd:658), including
rock_07, rock_moss, boulder, dead_tree (47-50); the static near-spawn rock clusters
(1043-1072), groves/pines (1124-1206) and karst peaks (1261-1267) are bare
MultiMesh/MeshInstance with no collision bodies: the player walks through boulders and
100+ m karst towers. Repro: run at any rock cluster or karst peak base.

### M2. Spawn-area features never follow edits (AC-2b)
Near foliage/rocks/groves/pines/karst are placed once from base_height_at
(894, 1021, 1106, 1179, 1243-1244) and never re-placed or removed when dig/raise/
place_block/remove_block change the ground: dig under a grove edge and the stalks float,
raise terrain and grass/rocks sink, place a block through a trunk. They do follow origin
shift (shift_origin moves _near_root/_features_root, 1506-1509; the instancer rides
smooth_terrain); placement accuracy itself is fine (see (b)).

### M3. Generator compile failure is not refused
ground.gd:399-402: a failed VoxelGeneratorGraph.compile() only push_error()s; the terrain
is built anyway, so an engine/addon change yields an empty or garbage world instead of the
is_usable()==false + error_text() refusal the meta path uses (427-431).

### L1. Edit feedback fires on failure
prototype.gd:259, 269, 296 play hit_block/hit_metal even when dig/raise/remove failed;
280 plays "hit_metal" when placing timber/stone.

### L2. World-fixed visuals vs origin shift
Triplanar textures sample wpos (ground_terrain.gdshader:59-63) and the cloud ring is built
at the world origin (prototype.gd:108-120): both slide against the terrain on
shift_origin. validation.md section 7.3 declares origin shift unsupported while
tests/test_world_gen_core.gd:265-328 tests it as working; no production caller exists —
reconcile before anything builds on it.

## AC-2 answers

(a) Streaming at 1 km: the spawn-only content (NearFoliage ~6.3k instances, rock clusters,
5 groves, 72 pines, 10 karst peaks + crown pines) never streams — it is static and
distance-culled (visibility ranges 132/176/210/300/330 m; karst peak meshes set none, so
they draw at any distance in frustum). Probe at 1 km: all still in the tree. The streamed
VoxelInstancer layer follows the viewer: grass count 6131 at spawn vs 6180 at 1 km —
regenerated around the new viewer, no accumulation; nothing fails to stream, nothing leaks.

(b) Follow dig/raise/blocks? No (M2). Follow origin shift? Yes (1506-1509), with the L2
caveat. Placement vs actual surface: <=3 mm (probe).

(c) Per-frame growth: none found. _pending_smooth is bounded by construction — overlapping
new edits supersede pending ones (1757-1767) and entries expire after <=8 attempts (~4 s);
probe: 15 spaced digs -> 15 pending, drained to 0. The cost is per-entry, not per-
play-time: each pending entry re-runs _smooth_evidence (1691-1721) every 500 ms = a full
query_surface (96-cell roof scan, 1921-1940) + up to 8 physics rays (1730-1755). All
caches (_foliage_assets, _near_positions/_meta, feature arrays) are built once in _ready
and read-only after; SQLite stores edited blocks only.

(d) Can a save be lost or mixed? Yes. H1 (F9 reload and close-save windows) and H3
(cross-seed mixing; silent loss when DBs are missing). The two-layer flush is also not
atomic: a crash between the smooth flush (2026-2028) and the block flush (2029-2031)
leaves the layers from different save points — narrow. Narrower still: replays do not bump
_edit_serial, so an edit rescued by a replay after the save snapshot is not flagged
unsaved (only bites with a crash). The normal path is sound: serial snapshot + dirty flag
(2032-2034) keeps in-save edits dirty; concurrent saves serialize (1986-1988); persist/seed
probes confirm cross-process reload.

(e) Can a delayed replay undo a later opposite edit? No. _queue_smooth_edit drops any
pending entry whose padded box intersects the new edit (1757-1767); the test is
conservative — overlapping spheres (distance < r+r') always have intersecting padded boxes
(disjointness needs >= r+r'+2 separation) — so every opposite edit supersedes the pending
one at enqueue, and the replay re-applies the same idempotent SDF sphere to current data.
The residual risk is the reverse: an edit whose block streams out before its first replay
(350 ms) no-ops and drains away silently — dropped, never undone.