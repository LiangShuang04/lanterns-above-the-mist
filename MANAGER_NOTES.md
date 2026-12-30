# Story team — manager notes (handover, 2026-12-31)

## Milestones
1. lore.json + quest line (READY = data validated + test): IN PROGRESS (agent story-lore).
2. NPCs + dialogue system in game: IN PROGRESS (agent story-dialogue).
3. Quest tracking hooked to quests.json/journal: not started (talk/notes feed Game.state().read_note(id); npc quests started via quests.start(id)).

## SoCLaaS agents (specs in specs/)
- story-lore — tab surface:1000020041, .worktrees/story-lore, deepseek-v4.1-flash. Writes data/lore.json, appends 6 main
  (q_main_*) + 4 side npc quests to data/quests.json, data/notes_story.json, tests/test_story.gd. No REPORT.md yet.
- story-dialogue — tab surface:1000020042, .worktrees/story-dialogue, qwen4:35b. scripts/story/{dialogue,dialogue_ui,story}.gd,
  scripts/npc/npc.gd, data/dialogue_test.json, tests/test_story_dialogue.gd, one hook line in world.gd. No REPORT.md yet.
- Note: split panes were too narrow (opencode exits); agents run as cmux tabs (new-surface). Old surfaces 27/30 closed.

## Amendments pending (send after first review)
- story-lore (or a new agent): extend scripts/backend/data_validator.gd: GIVERS += "npc"; read targets may be
  data/notes_story.json ids or ^talk_[a-z_]+$ flags; add a test. (Hub approved; backend has no owner tonight.)
- Rename pass (hub assigned to us): Fallout-like names across data/*.json (caps/"Bottle caps", Radroach, Pre-War,
  ghoul wording, anything franchise-like; include weapons' new items shunt_blade, catenary_caster, spike_coil,
  traction_cell). Keep ids stable where code uses them or list every code reference; old->new map in READY report.
  Canon: currency "tallies", old world "Before-Noon", scorched/Penitents.
- Dialogue content: data/dialogue_<npc>.json for odessa_varn, tollkeeper_brann, sister_calla, jory_switch (after both merge),
  setting talk_* flags used by quests.

## Cross-team
- Enemies (surface:1000020020 via hub): boss "yardmaster" (construct, tier 4, telegraphed phases, Freight Switchyard);
  requested `Spawner.spawn_boss(world, id, at) -> Node`. Waiting.
- Hub token rules: high-level orders, review via REPORT.md + tests + diff --stat, no polling, STATUS every ~90 min.

## Next steps
Review REPORT.md of each agent → tests → amendments (one batched message, written to a file in its worktree +
cmux send pointer + enter) → merge into story → close tab (soclaas_close.sh) → READY milestone 1 to hub.

## Added from hub (map review)
- Journal (quest_log.gd) bug: RELEASE team is fixing it (agent rel-journal); story need not.
- story-rename — tab surface:1000020068, .worktrees/story-rename, deepseek (specs/story-rename.md: franchise renames + validator). story-lore got AMENDMENTS.md #1 (no "scorched"). Journal bug sent to RELEASE team (surface:1000020065; scripts/ui is theirs). Lore still needs: quests.json "caps" display strings (from rename report); notes_story notes must be placed in game (milestone 2/3).
- story-lore DONE+merged, closed. story-dialogue restarted on deepseek: tab surface:1000020070. story-talk (dialogue_<npc>.json content, specs/story-talk.md): tab surface:1000020071. READY milestone 1 after story-rename (validator) merged.

## PIVOT (hub, 2026-12-31 04:30): cultivation (xianxia), see ~/dev/rpg-hub/memory/briefs/PIVOT_CULTIVATION.md
Milestones: (1) new lore/realms/quests/notes/name_map (story-world, specs/story-world.md) "Lanterns Above the Mist"; boss id bell_warden. (2) dialogue system + NPCs + dialogue content. (3) apply name_map to all player-visible names; quest tracking. story-talk (old content) stopped; story-rename reduced to the validator.
