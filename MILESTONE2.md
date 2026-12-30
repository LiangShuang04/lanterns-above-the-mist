# Milestone 2: move the enemy AI onto LimboAI (from your manager)

Read LIMBOAI_TASK.md first: files, interfaces that must not change, the checks. This file adds the API facts (you have no web access) and the manager's decisions.

## LimboAI v1.9.0 API (verified in this build via ClassDB)
- `LimboHSM` (extends LimboState, a Node): `add_transition(from: LimboState, to: LimboState, event: StringName)`, `set_initial_state(state)`, `initialize(agent: Node, parent_scope: Blackboard = null)`, `set_active(true)`, `update(delta)`, `get_active_state()`, `change_active_state(state)`, `anystate()` (use as `from` for transitions valid from any state), property `update_mode` (LimboHSM.IDLE / PHYSICS / MANUAL), signal `active_state_changed(current, previous)`.
- `LimboState` (Node, child of the HSM): override `_setup()`, `_enter()`, `_exit()`, `_update(delta)`; `dispatch(event)` fires a transition; `agent`, `blackboard`, `named(name)`, signals `entered/exited/updated`.
- `BTState` (extends LimboState): runs a `behavior_tree: BehaviorTree` while active; `success_event` / `failure_event` are dispatched when the tree finishes.
- `BehaviorTree` (Resource): `set_root_task(task: BTTask)`, `instantiate(...)`; `BTSelector`, `BTSequence` (composites; `add_child(task)`), `BTAction` / `BTCondition` (extend these in GDScript: override `_tick(delta) -> Status` returning SUCCESS, FAILURE or RUNNING; `_enter()`, `_exit()`, `_setup()`; `agent`, `blackboard`).
- `Blackboard`: `get_var(name, default)`, `set_var(name, value)`, `has_var(name)`.
- If you need any other signature, print it: `godot --headless --path . -s <script>` with `ClassDB.class_get_method_list("Cls", true)`.

## Decisions
1. Throttling: set the HSM `update_mode = LimboHSM.MANUAL` and call `hsm.update(delta)` from the existing `_tick()` LOD gate, so the current distance bands, seeded stagger and query budgets keep working (they are what keeps physics at 0.05-0.4 ms). Do not let LimboAI tick every enemy every frame.
2. You cannot use the editor, so you may BUILD the behaviour trees in code (one GDScript factory, `scripts/enemies/bt/trees.gd`, `static func for_behaviour(behaviour: String) -> BehaviorTree`) instead of hand-writing .tres files. Custom tasks go in `scripts/enemies/bt/tasks/*.gd` as LIMBOAI_TASK.md says.
3. `state` (the String other code reads) and `state_changed(enemy, state)` must keep firing with the same names and timing: drive them from the HSM's `active_state_changed`. Keep `transition(name)` working as a public method (tests and showcase call it): it should change the HSM's state.
4. Keep the windup telegraph timing exactly as now; keep every test in tests/test_enemies.gd passing WITHOUT weakening any assertion. You may add tests (one per behaviour tree at least: e.g. a thrower backs off when the player is close, a pack member circles).
5. Extension points for the new enemy types that come next (do these at the end, in enemy.gd, small and documented):
   - `func attack_names() -> Array[String]` (default: ["attack"]), `func choose_attack(distance: float) -> String`, `func on_windup(attack: String, duration: float) -> void`, `func on_strike(attack: String) -> void` (default = current strike()), `func weak_point_multiplier(point: Vector3) -> float` (default 1.0; when the model has a node named `weak_point` and `data.weak_point` exists, return data.weak_point.multiplier if `point` is within 0.45 m of it and it is exposed), `func on_death_fx() -> void` (default: nothing; calls `<Id>Fx.death(...)` when data.death_fx names a class that exists).
   - `take_hit(damage, from, impulse)` keeps its signature; add an optional 4th parameter `point := Vector3.INF` used for weak_point_multiplier, and make PlayerCombat.land_attack pass its contact point (one line in scripts/combat/player_combat.gd).
   - `Spawner.definitions()` also loads every `data/enemy_types/*.json` (one object each) after data/enemies.json, skipping entries whose spawn.groups is 0 for random spawning.
   - `static func spawn_boss(world: Node3D, id: String, at: Vector3) -> Node` on Spawner: builds that enemy at `at` under world's Enemies node, with the same navigation and player, and returns it (it has the `died` signal). Requested by the story team for the boss "yardmaster".
   - Subclasses: `scripts/enemies/types/<id>.gd` extends the enemy class; Spawner picks `res://scripts/enemies/types/<id>.gd` if it exists, otherwise the base script. Add one test that a dummy subclass is picked.
   - Model loading: if `res://assets/models/enemy_<build>.glb` exists use it, and take the base height from `data.body.height` when the build is not one of the four known ones; collision capsule radius from optional `data.body.radius` (default as now).

## Check
Everything in LIMBOAI_TASK.md, plus: physics-cost test <= 1.5 ms (report before/after), `tests/test_enemies.gd -- showcase <dir>` still runs, every tests/*.gd passes (run them one at a time; test_backend can fail 'Load:' checks when other teams' godot runs share user:// at the same moment: rerun it once before reporting a failure).
Write REPORT_LIMBOAI.md and say DONE.

## Added requests (do these in the same milestone)
- Weapons team owns scripts/combat/ and will mirror our hit_landed: its `kind` must be the attack kind "light" or "heavy" (not the hit sound). Change that and its test.
- Gameplay team: in Spawner.spawn(), after Navigation and PlayerCombat are built: if res://data/encounters.json exists and has "replace_random_spawns": true, skip the random spawn loop and return root. Add `static func make_enemy(def: Dictionary, uid: String, at: Vector3, world: Node3D) -> WastelandEnemy` (the placement code factored out, honouring Game.state().killed; spawn_boss uses it too). Tests for both.
