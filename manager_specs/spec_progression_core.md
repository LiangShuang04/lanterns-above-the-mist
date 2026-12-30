# TASK: Progression core (XP "Signal", levels "Lattice Tier", perk tree "Traces") — gameplay team, milestone 1a

Game: "The Rust Flats", post-apocalyptic + sci-fi action RPG (Godot 4.8, GDScript). The scavenger wears a salvaged, half-dead neural lattice. Killing things, finding sites and finishing jobs feeds it **Signal** (XP). Enough Signal raises the **Lattice Tier** (level) and gives **trace points**; points burn **Traces** (perks) into three **Circuits**: Arc (offense), Scrounge (loot), Marrow (survival).
Originality checked: searched Fallout/Wasteland perk systems, "grafts" (Griftlands, PoE), RIG (Dead Space), skill-tree addons. Our names (Signal, Lattice Tier, Trace, Arc/Scrounge/Marrow) and the trace effects below are our own. Do not rename them to anything from another game.

Library check (done by your manager): Godot Asset Library has skill-tree UI kits (Skill Tree Kit, Worldmap Builder, Tree Maps) and attribute addons (godot-gameplay-attributes, C++). Our need is ~12 perks + a multiplier table; a new GDExtension for it is not worth it. Use plain GDScript + JSON (FileAccess / JSON built-ins). No new addons.

## Files
Create:
- `scripts/gameplay/progression.gd` — the autoload (extends Node). All logic below.
- `scripts/gameplay/gameplay.gd` — `class_name Gameplay`, static helpers + the world hook.
- `scripts/gameplay/arc_discharge.gd` — the Overvolt/Discharge shock effect (damage + a short visual: an ImmediateMesh or MeshInstance3D line/flash, blue-white, gone in 0.25 s; no camera shake ever).
- `data/progression.json` — the data below (you write it, values exactly as given).
- `tests/test_gameplay.gd` — tests (pattern of tests/test_backend.gd: extends SceneTree, `check()`, prints `Result: N failure(s)`, `quit(0 if failures == 0 else 1)`, a timeout).
Touch (append only, nothing else in these files):
- `project.godot`: in [autoload] add `Progression="*res://scripts/gameplay/progression.gd"` after GameState; in [input] add action `perks` on physical key K (copy the exact format of the `journal` action).
- `scripts/world.gd`: ONE line right after `Spawner.spawn(self, terrain, ruin_rects)`: `Gameplay.install(self)`.
Must NOT touch: anything else (scripts/combat, scripts/enemies, scripts/backend, scripts/ui, scripts/player.gd, scripts/vitals.gd, other data/*.json, tests/run_tests.gd). If you need something from them, use their public API / signals / duck typing as described below.
Another agent is building the HUD + perk screen (scripts/gameplay/progression_hud.gd, scripts/gameplay/trace_screen.gd) against YOUR interface; do not create those files. `Gameplay.install` must instantiate them only if the scripts exist: `if ResourceLoader.exists("res://scripts/gameplay/progression_hud.gd"): world.add_child(load(...).new())` (same for trace_screen.gd).

## data/progression.json (exact)
```json
{
  "version": 1,
  "max_tier": 15,
  "xp_curve": {"base": 100, "growth": 1.3},
  "points_per_tier": 1,
  "tier_up_heal": 30,
  "xp": {"kill_tier": {"1": 20, "2": 45, "3": 110}, "elite_mult": 2.5, "discover_site": 40, "quest_done": 150, "rare_pickup": 15},
  "circuits": [
    {"id": "arc", "name": "Arc", "color": "#7fd4ff", "blurb": "Overdrive the lattice into your swing.", "traces": [
      {"id": "live_wire", "name": "Live Wire", "ranks": 3, "requires": [], "min_tier": 1, "text": "+8% melee damage per rank.", "effects": [{"stat": "melee_damage", "per_rank": 0.08}, {"stat": "heavy_damage", "per_rank": 0.08}]},
      {"id": "hammer_coil", "name": "Hammer Coil", "ranks": 2, "requires": ["live_wire"], "min_tier": 3, "text": "Heavy blows hit +15% harder per rank.", "effects": [{"stat": "heavy_damage", "per_rank": 0.15}]},
      {"id": "overvolt", "name": "Overvolt", "ranks": 1, "requires": ["hammer_coil"], "min_tier": 5, "text": "Every 5th blow that lands arcs to up to 3 enemies within 5 m for 12 damage.", "trigger": {"kind": "chain_arc", "every": 5, "targets": 3, "radius": 5.0, "damage": 12}},
      {"id": "discharge", "name": "Discharge", "ranks": 1, "requires": ["overvolt"], "min_tier": 8, "text": "Kills release a 4 m shock ring for 15 damage.", "trigger": {"kind": "kill_ring", "radius": 4.0, "damage": 15}}
    ]},
    {"id": "scrounge", "name": "Scrounge", "color": "#e8b45a", "blurb": "Read the scrap the way the old machines did.", "traces": [
      {"id": "magpie_eye", "name": "Magpie Eye", "ranks": 3, "requires": [], "min_tier": 1, "text": "Kills have a 10% chance per rank to drop an extra salvaged item.", "trigger": {"kind": "extra_drop", "chance_per_rank": 0.10}},
      {"id": "strip_down", "name": "Strip Down", "ranks": 2, "requires": ["magpie_eye"], "min_tier": 2, "text": "Kills yield 2-5 caps per rank.", "trigger": {"kind": "kill_caps", "min": 2, "max": 5}},
      {"id": "tuned_ear", "name": "Tuned Ear", "ranks": 2, "requires": ["strip_down"], "min_tier": 4, "text": "+15% Signal per rank.", "effects": [{"stat": "xp_gain", "per_rank": 0.15}]},
      {"id": "lucky_static", "name": "Lucky Static", "ranks": 1, "requires": ["tuned_ear"], "min_tier": 7, "text": "Magpie Eye drops roll one rarity higher.", "trigger": {"kind": "rarity_up"}}
    ]},
    {"id": "marrow", "name": "Marrow", "color": "#d46a5a", "blurb": "Teach the lattice to keep you breathing.", "traces": [
      {"id": "scab_weave", "name": "Scab Weave", "ranks": 3, "requires": [], "min_tier": 1, "text": "-6% damage taken per rank.", "effects": [{"stat": "damage_taken", "per_rank": -0.06}]},
      {"id": "gutter_feed", "name": "Gutter Feed", "ranks": 2, "requires": ["scab_weave"], "min_tier": 2, "text": "Each kill restores 4 health per rank.", "trigger": {"kind": "kill_heal", "per_rank": 4}},
      {"id": "clotting", "name": "Clotting", "ranks": 1, "requires": ["gutter_feed"], "min_tier": 4, "text": "Falling under 30 health regrows 2 health a second for 6 s (90 s cooldown).", "trigger": {"kind": "clot", "below": 30, "per_sec": 2, "seconds": 6, "cooldown": 90}},
      {"id": "last_light", "name": "Last Light", "ranks": 1, "requires": ["clotting"], "min_tier": 7, "text": "A killing blow leaves you at 25 health instead (180 s cooldown).", "trigger": {"kind": "last_light", "health": 25, "cooldown": 180}}
    ]}
  ]
}
```

## Interfaces (scripts/gameplay/progression.gd, autoload "Progression")
Signals:
- `signal xp_gained(amount: int, source: String, at: Vector3)` — `at` is Vector3.INF when not from a place.
- `signal tier_up(tier: int, points: int)`
- `signal traces_changed`
- `signal trace_fired(id: String, at: Vector3)` — when a trigger (chain_arc, kill_ring, extra_drop, kill_caps, kill_heal, clot, last_light) actually fires; the HUD uses it.
Vars: `xp: int` (total earned, never goes down), `tier: int` (starts 1), `points: int` (unspent), `ranks: Dictionary` (trace id -> rank), `data: Dictionary` (parsed progression.json).
Funcs:
- `xp_for_tier(t: int) -> int` — total Signal needed to REACH tier t: tier 1 = 0; step from t to t+1 = round(base * growth^(t-1)). So tier 2 = 100, tier 3 = 230, tier 4 = 399.
- `tier_progress() -> float` — 0..1 within the current tier (1.0 at max_tier).
- `add_xp(amount: int, source := "", at := Vector3.INF) -> int` — multiplies by `mult("xp_gain")`, rounds, adds, emits xp_gained, then raises tiers (possibly several), each tier: points += points_per_tier, heal `tier_up_heal` via `Game.vitals()` (clamp 100, emit its `changed`), emit tier_up. Returns the amount actually added. Capped at max_tier (xp keeps counting).
- `trace(id) -> Dictionary` (with its circuit id added as "circuit"), `all_traces() -> Array`, `rank(id) -> int`.
- `can_buy(id) -> String` — "" if allowed, else a reason key: "no_points", "max_rank", "locked_tier", "needs:<id>" (the required trace must have ≥1 rank).
- `buy(id) -> bool` — spends 1 point, rank+1, emits traces_changed.
- `reroute() -> int` — free respec: refunds every spent point, clears ranks, emits traces_changed, returns points refunded. (Not punishing: players are meant to experiment.)
- `mult(stat: String) -> float` — 1.0 + sum(per_rank * rank) of every owned trace effect with that stat; 1.0 for unknown stats; clamp to [0.1, 5.0]. This is what other teams' code calls by duck typing (`get_node_or_null("/root/Progression")`).
- `to_save() -> Dictionary` / `from_save(d: Dictionary) -> void` — {"version":1, "xp", "tier", "points", "ranks"}; from_save validates (unknown trace ids dropped, ranks clamped, points recomputed if inconsistent: points = (tier-1)*points_per_tier - spent, never negative) and emits traces_changed.
- `reset() -> void` — tier 1, xp 0, no ranks, 0 points.

## Where Signal comes from (connect in progression.gd, all by duck typing; guard every call)
- Kills: connect to every node entering the tree that is in group "enemy" (or has signal `died` and `spawn_uid`; see `_on_node_added` in scripts/backend/game_state.gd for the safe way to connect regardless of the signal's arg count). On died: xp = kill_tier[str(enemy.data.tier)] (enemy.gd has `data: Dictionary` with "tier"; default tier 1), × elite_mult if `enemy.get("elite")` is a non-empty Dictionary. `source` = "kill", `at` = enemy.global_position.
- Quest finished: `Game.state()` signal `quest_done(id)` → quest_done xp, source "quest".
- Site discovered: the HUD calls `show_banner(site)` on entering a site; we can't hook that. Instead: every 0.5 s check the player position against the ruins under `World/Ruins` (`Ruin%02d` nodes); the first time the player is within 9 m of a ruin's centre, add discover_site xp once per ruin (remember discovered ruin names; save them in to_save as "found": [names]). source "discover".
- Rare pickup: `Interactor` under the player has `signal picked(id, n)`; if `Game.items().get_item(id).rarity == "rare"`, add rare_pickup, source "loot". Connect in `Gameplay.install` (the Interactor is created after our hook line, so connect deferred / on node_added).
- Enemies must not give Signal twice (track instance ids or the spawn_uid).

## Trigger effects (in progression.gd unless noted; each emits trace_fired)
- chain_arc (Overvolt): connect to `PlayerCombat` (child of Player, created by the Spawner before our hook) signal `attack_hit(kind, count)`; count landed blows (sum of count); every `every`th landed blow, `ArcDischarge.chain(world, from_pos, targets, radius, damage)` hits the nearest N living enemies (group "enemy", `health > 0`) within radius of the player with `enemy.take_hit(damage, player.global_position)` and draws the arc line from the player chest to each.
- kill_ring (Discharge): on a kill, `ArcDischarge.ring(world, at, radius, damage)` — take_hit on every other living enemy within radius, draw an expanding ring (0.25 s). Guard against infinite recursion: a kill caused by a ring does not start another ring in the same physics frame (allow at most one ring per frame; chained kills may ring next frame — that's the fun).
- extra_drop (Magpie Eye): on a kill, chance = chance_per_rank*rank → spawn one item next to the corpse with `Pickup.create(id, 1)` added to the same parent the enemy's drop_loot uses (`enemy.get_parent().get_parent()`), at terrain height (see enemy.gd drop_loot). Item pick: from `Game.items().all_items()` with category in [material, consumable, junk, weapon, armor], rarity weights common 70 / uncommon 25 / rare 5; with lucky_static the rolled rarity moves up one (common→uncommon→rare). Use a RandomNumberGenerator you can seed (`var rng`), so tests are deterministic.
- kill_caps (Strip Down): `Game.state().caps += rng.randi_range(min, max) * rank` if Game.state() has "caps".
- kill_heal (Gutter Feed): health += per_rank*rank, clamp 100, emit vitals.changed.
- clot (Clotting): on `Game.vitals().hurt`, if health < below and off cooldown: regenerate per_sec for seconds (in _physics_process), then cooldown.
- last_light (Last Light): `Vitals.damage()` emits `hurt` BEFORE it checks `health <= 0` (read scripts/vitals.gd). So in the hurt handler, if health <= 0 and last_light is owned and off cooldown: set health = 25, start the cooldown, emit trace_fired. Then Vitals does not die. Add a test that proves this ordering still holds (so a refactor of vitals.gd that breaks it fails our test).
- Scab Weave (damage_taken mult): until the vitals hook exists, refund in the hurt handler: health += amount * (1 - mult("damage_taken")) (only when > 0 and not dead), BUT skip the refund if vitals already applies the multiplier itself: detect that once with a source check `FileAccess.get_file_as_string("res://scripts/vitals.gd").contains("damage_taken")`. Same idea is NOT needed for melee_damage (that hook is done by the combat owner; mult() is enough).

## Save / load (backend owns the save file; we keep a sidecar)
- On `Game.state().saved(slot)`: write `to_save()` to `Game.state().save_path(slot).get_basename() + ".progress.json"` with `GameStateScript.write_json_atomic` if available (static func on scripts/backend/game_state.gd; call it via `Game.state().write_json_atomic(path, data)`), else FileAccess.
- On `Game.state().loaded(slot)`: read that sidecar if it exists and `from_save`; if missing, `reset()`.
- On startup (autoload _ready): if Game.state() exists and has_save("auto") and the sidecar exists, load it (the backend continues the auto save on start). Respect `Game.state().save_dir` (tests change it).
- When the player respawns after death (Vitals `died` then health back > 0): keep ALL xp, tier and traces (the death loop must not be punishing).

## Gameplay helper (scripts/gameplay/gameplay.gd)
```
class_name Gameplay
static func progression() -> Node   # get_node_or_null("/root/Progression") via Engine.get_main_loop()
static func mult(stat: String) -> float   # progression().mult(stat) or 1.0
static func install(world: Node3D) -> void  # world hook: tells Progression the world (progression.attach_world(world)), adds HUD/screen scripts if they exist
```
Progression must also work with no world (headless tests) and when the world is freed and rebuilt (scene reload): disconnect cleanly, no errors.

## Check (all must hold; paste the output in REPORT.md)
1. `godot --headless --path . --import` twice.
2. `godot --headless --path . --check-only --script res://scripts/gameplay/<each>.gd` clean (Effekseer frame_pre_draw noise is known/harmless).
3. `godot --headless --path . --script res://tests/test_gameplay.gd` → all PASS, exit 0. At least these checks: xp_for_tier values (1→0, 2→100, 3→230, 4→399); add_xp crossing two tiers at once gives 2 points and 2 tier_up signals; tier_up heals (set health 50, tier up → 80); xp_gain mult applies; can_buy reasons (no_points, locked_tier, needs:<id>, max_rank); buy + reroute refunds all; mult("melee_damage") with live_wire rank 2 = 1.16; mult("unknown") = 1.0; to_save/from_save round trip and a corrupted save (unknown id, rank 99, negative points) is repaired; sidecar file written on GameState.saved and read on loaded (use a test save_dir under user://test_gameplay_saves and delete it after); with main.tscn loaded: killing a real enemy (call take_hit with its full health) gives the right kill Signal exactly once; Gutter Feed heals on kill; Magpie Eye with rank 3 and a seeded rng drops an item next to the corpse; Last Light saves you from a lethal `Game.vitals().damage(999)` (vitals.dead stays false, health 25) and the second lethal hit within the cooldown kills; Overvolt fires on the 5th landed blow (emit PlayerCombat.attack_hit yourself) and damages a second enemy; Discharge ring does not recurse forever (two enemies at 1 m, kill one: finite, no stack overflow).
4. `godot --headless --path . --script res://tests/run_tests.gd` and EVERY other tests/test_*.gd still pass (exit 0) — do not break other teams.
5. `godot --path . --script res://tools/perf.gd -- gameplay` if tools/perf.gd exists: within +0.5 ms of the number you get on a clean checkout (run both and report both).
Write REPORT.md: files + functions, every test output, perf numbers, what is not done. Then say DONE.
