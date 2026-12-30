# Map team: manager notes (2026-12-31)

## Milestone status
- Branch `map`: minimap, full paper map (M), fog of war, markers and tests are built and committed (4f492f8).
- All 7 suites passed: run_tests 48, audio 21, backend 41, character 11, enemies 91, map 41, ui 61.
- Perf, timed directly: at most 0.06 ms/frame on average, 0.45 ms on redraw frames. perf.gd swings ±3 ms under machine load.
- Screenshots: /private/tmp/claude-501/s/247682540496/scratchpad/shots/final_*.png
- Code: scripts/map/{map_data,map_art,minimap,world_map,map_ui}.gd, data/map_layout.json,
  tests/test_map.gd, tools/map_shots.gd; one hook line in world.gd; `map` = M input in project.godot.

## SoCLaaS agents
- NONE running. soclaas_spawn.sh was denied by the Claude permission classifier, and so was the cmux
  reply to the hub. Both specs are ready to spawn (parent worktree .worktrees/map):
  - map-backend-tests (deepseek-v4.1-flash): /private/tmp/claude-501/s/247682540496/scratchpad/specs/map-backend-tests.md
    tests/test_map_backend.gd: Game.state().explored + map_markers() through a GameState stand-in.
  - map-declutter (qwen4:35b): /private/tmp/claude-501/s/247682540496/scratchpad/specs/map-label-declutter.md
    world_map.gd only: labels on the full map stop overlapping.
  The scratchpad can be cleared: copy the specs before relying on them.

## Cross-team
- Waiting on backend: `explored` (PackedByteArray 64x64) and `map_markers()`. The map uses them when present
  and falls back to its own fog grid until then (that fog is not saved across quits).
- Waiting on audio: sound events map_open, map_close, map_ping (silent until added).
- BUG for UI/hub: QuestLog (scripts/ui/quest_log.gd) cannot read the real GameState.quests object, so the
  HUD tracker and journal never show active quests. The map reads quests.active itself.
- At runtime the map moves the HUD quest tracker under the minimap (y=224) and wraps the camera hint.

## Next steps
1. Spawn the two agents from the specs; review their REPORT.md, tests and screenshots; merge into map.
2. Rerun all checks, then send READY to the hub.
3. Known limits: no workbench/campfire stations exist in the world yet (they show only through
   map_markers()); notes that have been read get no pins; region positions are hand-placed.

## Update (second manager)
- M1 merged (272a0e2, label declutter) and reported READY to hub.
- Running: map-backend-tests surface:1000020026 (qwen4); map-full-polish surface:1000020052 (deepseek, world_map.gd);
  map-icons surface:1000020053 (qwen4, map_art/minimap/map_ui/beacon). Check .worktrees/<name>/REPORT.md.
- Scripts: scratchpad /private/tmp/claude-501/s/333615900973/scratchpad/check.sh <worktree> runs all checks.
- M3 later: story/gameplay markers once data/lore.json, data/encounters.json land.
