# Gameplay team — manager notes (2026-12-31)
Branch `gameplay` (from integrate f7982a5). Specs sent to agents: manager_specs/*.md (each agent also has it as TASK.md).

## Milestones
- M1 progression + perks + HUD: IN PROGRESS (gp-core + gp-ui). Nothing merged into `gameplay` yet.
- M2 encounters (camps/ambush/patrol/dread/relay respawn masts, loot tiers): IN PROGRESS (gp-encounters).
- M3 balance pass (gpt-oss-120b for numbers) + fun 10-min first session: not started.
- Hub-assigned: parallel-safe save tests in tests/test_backend.gd (gp-backend-tests); include in a READY.

## SoCLaaS agents (all in cmux workspace:1000020001 "gameplay agents" unless noted)
| name | surface | worktree | model | doing |
|---|---|---|---|---|
| gp-core | 1000020036 | .worktrees/gp-core | deepseek-v4.1-flash | autoload Progression (scripts/gameplay/progression.gd, gameplay.gd, arc_discharge.gd), data/progression.json, tests/test_gameplay.gd, project.godot autoload+K "perks", 1 hook line in world.gd |
| gp-ui | 1000020032 | .worktrees/gp-ui | qwen4:35b | progression_hud.gd, trace_screen.gd, signal_popup.gd, tests/test_gameplay_ui.gd |
| gp-encounters | 1000020044 | .worktrees/gp-encounters | deepseek-v4.1-flash | encounters.gd, salvage_cache.gd, relay_mast.gd, loot_tiers.gd, data/encounters.json, tests/test_gameplay_encounters.gd |
| gp-backend-tests | 1000020045 | .worktrees/gp-backend-tests | glm-5.3-flash | unique per-run user:// paths in tests/test_backend.gd |
Pending amendment for gp-core: NONE to send — the Scab Weave hurt-refund fallback stays (it auto-disables once vitals.gd contains "damage_taken"). Do NOT have our agents edit player_combat.gd/vitals.gd/player.gd (classifier blocked it; owners do it).
Pane note: cmux `agent message` doesn't wake idle opencode; type into the pane (cmux send + send-key enter). Splits can fail no_space → use a new surface/workspace.

## Cross-team
- Waiting on weapons: land_attack hook `amount *= gp.mult('heavy_damage'|'melee_damage')` via /root/Progression.
- Waiting on character (owns vitals.gd now): vitals.damage `taken *= gp.mult('damage_taken')`; player.gd RUN_SPEED * gp.mult('run_speed').
- Waiting on enemies: Spawner skips random spawns when data/encounters.json has replace_random_spawns true; `Spawner.make_enemy(def, uid, at, world) -> WastelandEnemy`.
- Story team owns rename of 'charred_radroach_jerky' (reads as Fallout).

## Next steps
1. On each REPORT.md: run import x2, check-only, all tests/*.gd, windowed shots; batch amendments; merge agent branch into `gameplay` (--no-ff); close pane + worktree with soclaas_close.sh.
2. Merge gp-core first, then gp-ui (needs core's interface), then wire `Encounters.spawn(world)` into Gameplay.install (by an agent), then gp-encounters.
3. Playtest in a window, note boring parts, READY M1 to hub (surface:1000020000), then M2, then M3 (balance with gpt-oss-120b).
Token budget (hub): high-level orders, read REPORT.md + diff --stat only, check every 20-30 min, STATUS every ~90 min.
