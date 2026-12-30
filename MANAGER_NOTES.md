# Gameplay team — manager notes (2026-12-31, after the CULTIVATION pivot; brief: ~/dev/rpg-hub/memory/briefs/PIVOT_CULTIVATION.md)
Branch `gameplay` has: integrate (pivot commit), backend-tests fix, progression core (gp-core). 8 suites pass. No READY sent yet.
Milestones: (1) merge built systems (HUD gp-ui + encounters gp-encounters still finishing, told to stay re-skinnable); (2) realms/stages + in-world tribulation breakthrough; (3) herbs + furnace alchemy; (4) re-themed encounters + fun first session. Then take from ~/dev/rpg-hub/memory/backlog.md.

| agent | surface | model | task |
|---|---|---|---|
| gp-ui | 1000020032 | qwen4:35b | progression HUD/screens |
| gp-encounters | 1000020044 | deepseek | encounters, caches, respawn masts, loot tiers |
| gp-cultivation | 1000020083 | deepseek | manager_specs/gp-cultivation.md |
| gp-alchemy | 1000020085 | glm-5.3-flash | manager_specs/gp-alchemy.md |
Panes: workspace:1000020001; new-split fails no_space → `cmux new-surface --workspace workspace:1000020001 --command <wt>/.opencode_launch.sh` then send-key enter after 20 s.
Merge: commit only the agent's own files (never its opencode.json/TASK/REPORT), merge --no-ff, all tests, soclaas_close.sh.
Story names realms/insights/pills. Asked hub who owns the qi pool. Other teams' hooks (Progression.mult in combat/vitals/player) still pending. UI bugs → release team (surface:1000020065).
