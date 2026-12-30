# TASK: story-talk — dialogue content for the four NPCs

## Goal
Write data/dialogue_odessa_varn.json, dialogue_tollkeeper_brann.json, dialogue_sister_calla.json,
dialogue_jory_switch.json: branching, characterful, original (voices from data/lore.json "characters"), with a few
real player choices, so the 6 main and 4 side quests in data/quests.json (giver "npc") can be started and finished.

## Rules
- Read specs/story-dialogue.md section "Data shape" (exact JSON format, conditions, effects) and follow it exactly.
- NPCs start quests (start_quest) at the right time: main quests in chain order, each offered only when the previous
  is done; side quests by their NPC. Set every talk_* flag the quests' read steps need. After q_main_yard_hands, the
  Yardmaster conversation may use spawn_boss ["yardmaster","Freight Switchyard"] when q_main_last_freight starts.
- Every state (not started / active / done) has sensible lines. Odessa gives the ending.
- Positions: site = a landmarks site name; Odessa near the Dispatch Quarter or ticket yard, choose sensibly.
- Words never used: vault, pre-war, radroach, ghoul, scorched, caps (say "tallies"; effect key "caps" is allowed).

## Files
CREATE the four JSON files and tests/test_story_talk.gd (run_tests.gd pattern, loads JSON only): all next ids exist,
every node reachable, only the cond/effect keys in the spec, every npc quest is startable by exactly one NPC, every
talk_* target in quests.json is set by some node. Touch nothing else.

## Check
--import twice; the new test and tests/test_story.gd pass. REPORT.md, then DONE.
