# Enemies manager notes (2026-12-31 ~03:45)
## Milestones
- M1 (perf/looks/hit_landed): committed ca7dc21. Tests: all pass (enemies 92 PASS, physics overhead 0.05-0.4 ms vs 1.5 budget; test_backend 'Load:' flakes = shared user:// with other teams' godot runs, passes on rerun). NOT yet reported READY: waiting on AMEND_1.md (showcase hides 'Loading' overlay + CanvasLayers, out dir arg, closeup shot; profile/showcase/elites arg parsing; idle/alert rig animates within 12 m). Coder A's edits to enemy.gd/test_enemies.gd are uncommitted WIP on purpose. After DONE: review, run all tests + windowed showcase (`godot --path . --script res://tests/test_enemies.gd -- showcase <dir>`), commit, send hub READY.
- M2 (LimboAI): spec ready in MILESTONE2.md (API facts verified via ClassDB, MANUAL update from the LOD gate, trees built in code, extension points for new types, spawn_boss, data/enemy_types/*.json loading, + hit_landed kind "light"/"heavy" for weapons, + gameplay's replace_random_spawns & Spawner.make_enemy). Give it to coder A after M1 is done (type into its pane).
- M3 (sci-fi enemies), asset phase running; specs in docs_mgr/ (common + per enemy). Behaviour phase follows M2 (subclasses scripts/enemies/types/<id>.gd).
## SoCLaaS agents (all opencode; message them by typing into the pane, `cmux agent message` does NOT wake idle opencode)
- coder A: surface:1000020016, worktree .worktrees/enemies, deepseek-v4.1-flash: doing AMEND_1.md, then MILESTONE2.md.
- en-gleaner: surface:1000020033, .worktrees/en-gleaner, gpt-oss-120b: Line Gleaner tethered salvage drone. Round 1 REJECTED (sculta build fails 'emission'->'emissive', no .glb, preview simplified, report unverified); AMEND_1.md sent.
- en-tamper: surface:1000020034, .worktrees/en-tamper, glm-5.3-flash: Ballast Tamper track-maintenance mech. Running.
- en-signalsick: surface:1000020039 (tab), .worktrees/en-signalsick, qwen4:35b: Signal-Sick mutant with railway semaphore lamp grafts. Running.
- en-yardmaster: surface:1000020038 (tab), .worktrees/en-yardmaster, qwen4:35b: BOSS The Yardmaster gantry crane (story team's spec). Running.
- Review each: render with `sculta eval --scene --out <scratch>.glb --render <scratch>.png <sculta>` and look; run its preview windowed; check REPORT claims. Merge with --no-ff into enemies, then soclaas_close.sh <surface> <worktree>.
## Cross-team
- Story: boss yardmaster, Spawner.spawn_boss(world,id,at)->Node w/ died, 3 phases, Freight Switchyard; rename 'ghoul' faction when lore.json names it.
- Weapons: owns scripts/combat/; hit_landed kind = light/heavy (in M2).
- Gameplay: replace_random_spawns + Spawner.make_enemy (in M2).
- Graphics: will offer a shared Materials helper (their M2); adopt it when it lands.
## Originality checked
ARC Raiders drones/giants, Doom mecha zombies, System Shock maintenance bots, Fallout ghouls, Guns of Eschaton turntable train boss; names Line Gleaner/Ballast Tamper/Yardkeeper/Signal-Sick unused.
## Hub rule: token budget: high-level orders, read REPORT + test output, no polling, STATUS every ~90 min.
- Hub 03:5x: merge integrate (bfa4892) into enemies before next READY (after M2 commit). Bark-drawn-twice bug given to coder A with M2.
- Hub: M1 merged to main (872d90f). Manager docs stay out of main. M3 review bar: strong silhouettes, emissive tech parts, textured worn materials (graphics Materials helper).
- Hub: after milestones take next item from ~/dev/rpg-hub/memory/backlog.md (mark 'taken by enemies') or propose one; never idle. UI bugs -> release team surface:1000020065 (owns scripts/ui/).

## PIVOT 2026-12-31 ~04:30: original cultivation (xianxia) RPG (~/dev/rpg-hub/memory/briefs/PIVOT_CULTIVATION.md)
- Sci-fi agents closed (WIP on branches en-gleaner/en-yardmaster/en-signalsick); tamper merge reverted.
- M2 (LimboAI, coder A surface:1000020016) continues. New M3: spirit beasts, demonic cultivator, guardian construct, realm boss.
- SoCLaaS 429 "queue full" stops agents: run few at once; waiter script in scratchpad/wait.sh reads ~/.local/share/opencode/opencode.db.
