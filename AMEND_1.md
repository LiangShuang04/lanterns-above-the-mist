# Amendments from your manager (Claude, enemies team)
Review of your brief: tests pass and perf is 0.05-0.4 ms, good; it is committed (ca7dc21). Three amendments, all in files you own:

1) tests/test_enemies.gd showcase(): the screenshots show only the UI loading overlay (main's child node "Loading", a LoadingOverlay added by scripts/ui/game_ui.gd) because it covers the screen. Before capturing: `var l := main.get_node_or_null("Loading"); if l: l.free()` and hide every CanvasLayer under main (`for n in main.find_children("*", "CanvasLayer", true, false): n.visible = false`). Take the output dir from the first user arg that does not start with "-" (default /private/tmp/enemies-review). Add a third capture `enemy_closeup.png`: camera 1.8 m in front of the humanoid raider at chest height, looking at its face.
2) tests/test_enemies.gd _run(): `"profile" in OS.get_cmdline_user_args()` never matches `-- --profile`. Accept both "profile" and "--profile"; same for "showcase" and "elites".
3) scripts/enemies/enemy.gd _tick(): the rig is now skipped for idle/alert at every distance, so enemies near the player stand frozen like mannequins. Keep the skip only when distance >= 12 m; within 12 m idle/alert enemies must animate (breathing, head turning toward the player). Keep the physics-cost test <= 1.5 ms.

Then: import twice, --check-only on both files, run tests/test_enemies.gd and tests/run_tests.gd, add a section to REPORT.md, and say DONE.
