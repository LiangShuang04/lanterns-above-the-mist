# TASK: Encounters — camps, ambushes, patrols, salvage caches and relay masts — gameplay team, milestone 2

Game: "The Rust Flats", post-apocalyptic + sci-fi action RPG (Godot 4.8, GDScript, Jolt). A ruined rail depot on a 128×128 m map (walls at ±60.5 m); the player starts near (0, 0). Enemies: data/enemies.json (8 types, tiers 1-3; factions beast, raider, ghoul, construct). They are `WastelandEnemy` (scripts/enemies/enemy.gd) placed today by `Spawner.spawn` (scripts/enemies/spawner.gd) at random.
Goal: make the map a **difficulty curve you can read**: safe near the start, harder the further out, with authored encounters that each have a payoff. No level scaling: danger is fixed per place, and the player sees it coming.
Originality checked (manager): open-world camp/ambush/patrol design articles (Elden Ring analysis, gamedeveloper.com difficulty articles); our camps/caches/relay masts are generic mechanics with our own names and fiction below. Keep these names.

Library check (manager): all built in — Area3D (triggers), GPUParticles3D (ambush tell, cache glow), OmniLight3D, NavigationServer3D via the existing `EnemyNavigation`. No addon needed.

## Fiction (use these names)
- **Scrap camps**: raider lean-tos around a burning drum. Each guards a **Salvage Cache** (a locked crate with a cyan status lamp: red while any camp member lives, cyan when the camp is clear).
- **Sand traps** (ambushes): sump crawlers buried in drift sand; a fair tell — the sand twitches (a small dust GPUParticles3D puff every 2-3 s) at the spot before they burst out when the player comes within `trigger_radius`.
- **Rail patrols**: dust reavers walking a route along the old track between waypoints.
- **Dread sites**: one tier-3 heavy (bloated_penitent / rail_scarecrow, forced elite) far from the start, guarding a tier-3 cache.
- **Relay masts**: dead depot signal relays (a thin pole with a box and a dark lamp). Press E (the existing Interactor prompt flow: read scripts/interactor.gd to see how to be interactable — group / method it expects) to rewire one: the lamp turns cyan, it becomes the **respawn point** (set `Game.state().start_position` and `start_yaw` — public vars on the backend), you get +15 health and Signal, and a toast "Relay rewired — you'll wake here". The death loop is not punishing: you keep everything and wake at the last relay.

## Files
Create:
- `scripts/gameplay/encounters.gd` — `class_name Encounters`, `static func spawn(world: Node3D) -> Node3D` (creates `World/Encounters`), plus the runtime node logic (camp clear checks, ambush triggers, patrol stepping).
- `scripts/gameplay/salvage_cache.gd` — `class_name SalvageCache extends StaticBody3D` (the crate: a box mesh 0.9×0.6×0.6 with a lid, the lamp, interactable when unlocked; opening spills its loot as `Pickup`s and plays `Game.sfx("pickup")`).
- `scripts/gameplay/relay_mast.gd` — `class_name RelayMast extends StaticBody3D`.
- `scripts/gameplay/loot_tiers.gd` — `class_name LootTiers`, `static func roll(tier: int, rolls: int, rng: RandomNumberGenerator) -> Array` of {id, count}: picks from `Game.items().all_items()` by rarity weights per tier (tier 1: common 75 / uncommon 22 / rare 3; tier 2: 45/43/12; tier 3: 15/50/35), categories weapon/armor/consumable/material/tool (no junk in caches), at least one consumable per cache.
- `data/encounters.json` — the authored encounter list (schema below; you author it: 4 camps, 3 sand traps, 2 rail patrols, 1 dread site, 4 relay masts).
- `tests/test_gameplay_encounters.gd` — tests (pattern of tests/test_backend.gd).
Must NOT touch: every other file. In particular not scripts/enemies/* (the enemies team), not world.gd/project.godot, not scripts/gameplay/progression.gd, gameplay.gd, progression_hud.gd, trace_screen.gd (other agents are writing those right now; your manager wires `Encounters.spawn(world)` into the world hook later). For your tests, call `Encounters.spawn(main)` yourself after loading main.tscn.

## data/encounters.json schema
```json
{
  "version": 1,
  "replace_random_spawns": false,
  "rings": [{"max_dist": 22, "name": "Platform Shade", "danger": 0}, {"max_dist": 36, "name": "Switch Flats", "danger": 1}, {"max_dist": 48, "name": "Outer Rails", "danger": 2}, {"max_dist": 99, "name": "Dead Line", "danger": 3}],
  "encounters": [
    {"id": "camp_ticket_yard", "kind": "camp", "name": "Ticket Yard Camp", "anchor": "Ruin01", "offset": [3, 2], "danger": 1,
     "members": [{"enemy": "dust_reaver", "count": 2}, {"enemy": "scrap_slinger", "count": 1}],
     "cache": {"tier": 1, "rolls": 3}, "xp_bonus": 40},
    {"id": "trap_drift_a", "kind": "ambush", "anchor": "Ruin05", "offset": [-4, 0], "danger": 2, "trigger_radius": 6.0, "members": [{"enemy": "sump_crawler", "count": 2}]},
    {"id": "patrol_east_rail", "kind": "patrol", "danger": 1, "route": [[20, -6], [44, -6], [44, 8]], "members": [{"enemy": "dust_reaver", "count": 2}]},
    {"id": "dread_north", "kind": "dread", "name": "The Penitent's Dock", "anchor": "Ruin17", "offset": [0, 4], "danger": 3, "members": [{"enemy": "bloated_penitent", "count": 1, "elite": true}], "cache": {"tier": 3, "rolls": 4}, "xp_bonus": 150},
    {"id": "relay_platform", "kind": "relay", "name": "Platform Relay", "at": [6, 9], "xp_bonus": 25}
  ]
}
```
- `anchor` is a ruin node name under `World/Ruins` (Ruin00..Ruin19; the world is seeded, so ruins are always in the same place) plus `offset` [x, z] metres; or `at` [x, z] absolute. Resolve to a free spot: if the point is inside/near a ruin or prop (use `Spawner.valid_location(p, rects, start)` from scripts/enemies/spawner.gd, but note it refuses < 20 m from the start, so relays may sit closer: write your own small check for relays), nudge outward in a spiral (0.5 m steps, max 8 m).
- Place encounters so `danger` matches the ring the spot falls in (danger ≤ ring danger + 0, i.e. never a danger-3 encounter in the Platform Shade). The test checks this. One relay must be within 12 m of the start (the first respawn point is free), the others spread out (one per ring 1-3).
- Ruin positions are deterministic but you can't see them: write a tiny headless helper in your test (or a scratch script you delete) that prints every `World/Ruins/RuinNN` global position and distance from (0,0), then author anchors from that output. Sites (named groups of ruins) are in data/landmarks.json — name camps after the site they're in.
- Total enemies placed by encounters ≤ 22 (perf: they are on top of the random Spawner until it is switched off).

## Runtime behaviour
- Enemies: create with `var e := preload("res://scripts/enemies/enemy.gd").new(); e.configure(EliteAffixes.roll(def, uid), uid, player, nav)` where def is the enemies.json entry (forced elite: if `"elite": true`, re-roll with different uid salts until `EliteAffixes.roll` returns an elite, max 20 tries, else fall back to plain), `nav` = `World/Enemies/Navigation` (an `EnemyNavigation`), `player` = `World/Player`; add under `World/Enemies` (so every system that scans that node sees them), set `global_position` on the terrain height (`World/Terrain` data.get_height) and `home`. uid = "<encounter id>#<n>" — stable across runs. Skip uids in `Game.state().killed` (duck-typed; if all members of a camp are already killed, its cache starts unlocked; if the cache was opened — remember opened cache ids yourself and save them, see below — it starts open and empty).
- Camp: when every member is dead → cache unlocks (lamp cyan, short OmniLight pulse), `Progression` (duck typed: `get_node_or_null("/root/Progression")`) `add_xp(xp_bonus, "camp", cache position)` if it exists, HUD banner if the HUD (group "hud") has `banner_line`: `banner_line("CAMP CLEARED", name)`.
- Ambush: members spawn hidden underground (position y −1.5, `process_mode = DISABLED`, invisible); when the player comes within trigger_radius: they rise to the surface over 0.4 s with a dust burst, then are enabled and set to state chase (`transition("alert")`). The tell particles run until triggered. Check the trigger at 5 Hz, not per frame.
- Patrol: every 4 s set each living, non-fighting member's `home` (public var on the enemy) to the next waypoint once the pack is within 3 m of the current one (enemies idle/patrol around home on their own; see enemy.gd "idle"/"patrol" states). Don't change it while the member's `state` is alert/chase/attack.
- Dread: like a camp with one member; banner "DREAD SITE" + name when the player first comes within 25 m (warning), `banner_line("DREAD CLEARED", name)` on kill.
- Relay: see Fiction. Only one relay is "current"; rewiring another makes it current (old one stays lit but not current: lamp dim cyan vs bright cyan).
- Save: write `{"opened_caches": [...], "relays": [...], "current_relay": id}` into a sidecar next to the backend save on `Game.state().saved(slot)` (`Game.state().save_path(slot).get_basename() + ".encounters.json"`), and read it back on `loaded(slot)`; on load, restore relay lamps and set the respawn point to the current relay.
- Performance: no per-frame work besides the 5 Hz checks; all timers via a single `_physics_process` on the Encounters node; within +0.5 ms of the baseline in tools/perf.gd.

## Check (paste outputs in REPORT.md)
1. `godot --headless --path . --import` twice; `--check-only` clean on each new script.
2. `godot --headless --path . --script res://tests/test_gameplay_encounters.gd` → all PASS, exit 0. Test at least: encounters.json validates (ids unique, kinds known, enemy ids exist in enemies.json, anchors exist, tiers 1-3, danger matches ring, ≤ 22 members, one relay within 12 m of start); after `Encounters.spawn(main)` every member exists under World/Enemies with the right uid, on the ground (|y - terrain height| < 0.3) and not inside a ruin rect; killing all members of a camp unlocks its cache and opening it spawns ≥ 1 pickup incl. a consumable; a killed uid in Game.state().killed is not respawned; an ambush is hidden until the player is moved within its radius, then active and chasing; a patrol's home advances to the next waypoint; rewiring a relay sets Game.state().start_position to it; the sidecar round-trips; LootTiers.roll weights: 2000 rolls of tier 3 give rare share 30-40 %.
3. `tests/run_tests.gd` and every other tests/test_*.gd still pass.
4. Your manager checks it in a window (you can't open one).
Write REPORT.md with the printed ruin positions you used, files + functions, test output, perf, what is not done. Then say DONE.

## Amendment
The enemies team is adding `static func Spawner.make_enemy(def: Dictionary, uid: String, at: Vector3, world: Node3D) -> WastelandEnemy`. Use it when `Spawner` has that method (check with `Spawner.new().has_method` or a `has_method` on the script); otherwise fall back to the configure() path above. Use per-run unique user:// test folders (include OS.get_process_id()) and delete them after.
