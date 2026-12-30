# Browser RPG — Working Rules

## Roles
- **Command hub:** the Claude session in cmux surface:1000020000. It plans, starts teams, reviews READY work (full diff, every check, a windowed run) and merges it into `main`. Its persistent memory is `~/dev/rpg-hub` (AGENTS.md + memory/; the team format is memory/briefs/MANAGER_FORMAT.md).
- **Teams:** one **Claude manager** per team, managing **SoCLaaS coding agents** (opencode, free) who write ALL the code and content. Managers write no code: they spec, search for existing solutions, review, send amendments until the work is production quality, then report READY to the hub. Managers may spawn SoCLaaS agents (`~/dev/rpg-hub/bin/soclaas_spawn.sh`); the hub may start more managers.
- **Every agent** gets its own git worktree (with `graphify update .` run in it) and its own cmux pane, which is closed when it is done.
- **Codex (Astra and others):** only sparingly, when the user's Codex limit allows; token-heavy work stays on SoCLaaS.
- **Before anything is built:** search online for an existing library, addon or Godot built-in; before any content or design, search for existing ideas so ours is original.

## Generating game content with opencode
Run from the repo with:

```sh
opencode run --dir ~/dev/rpg --model soclaas/deepseek-v4.1-flash "<task + JSON schema + names already used>" < /dev/null
```

- Always redirect stdin from `/dev/null`: from a non-interactive shell `opencode run` otherwise waits on stdin forever and never calls the model.
- Use `soclaas/nemotron3.5:30b` instead for bulk data (large lists, many variants).
- Every prompt includes: the task, the exact JSON schema expected, and the list of names already used (so it doesn't duplicate).
- Output is **text only** (`opencode.json` denies edit and bash). Claude extracts the JSON, validates it against the schema (and checks for duplicate names / out-of-range values) **before** saving it to the repo.
- **Never use `--auto`.**

## Task specs
Every delegated task must state:
1. **Files** — which files it creates or touches (and which it must not touch).
2. **Interfaces** — the types, function signatures, events or data shapes it must expose or consume.
3. **Check** — a concrete command or observable behavior that proves it works (e.g. `tests/run_tests.gd` passes and the player moves with WASD in the running game).

## Parallel work
- Each parallel coding agent gets its **own git worktree** (`git worktree add ../rpg-<task> -b <task>`). No two agents share a working tree.

## Merging
- Nothing merges until Claude has **read the full diff** and **run the game** (the checks under Stack, plus playing it in a window).
- Commit and merge only after the user has seen the result when they have asked to.

## Game design
- **Theme:** an original cultivation (xianxia) world: cultivators rise through realms by gathering spirit energy, refining pills and comprehending techniques; misty mountains, sects, spirit beasts. All generated content must fit this tone. (Post-apocalyptic and sci-fi were dropped on 2026-12-31.)
- **Originality:** everything is original: no names, characters, factions, designs, lore, music or layouts from existing games, films or books. Web-check existing ideas first and make ours clearly different.
- **Combat:** real-time action in the world (hit and dodge, no separate battle screen). Spells (techniques cast from spirit energy) are the main attacks, with sword arts as melee; no guns. Free movement, not grid-stepped.
- **View:** 3D, third-person camera following behind the player.

## Stack
- Godot 4.8 + GDScript, Jolt physics. Addons: Terrain3D, Voxel Tools (godot_voxel), Effekseer. Built in: navigation (Recast), FastNoiseLite, meshoptimizer LODs.
- After cloning: `tools/install_addons.sh` (addon binaries are not committed), then `python3 tools/fetch_assets.py` (the CC0 Poly Haven scans in `assets/polyhaven/`, ~95 MB, not committed; needs Pillow and gltfpack). Without them the game falls back to plain materials. APIs, CLI and gotchas: the `godot-game-stack` skill.
- Layout: `scenes/`, `scripts/`, `assets/models/`, `data/` (game content JSON), `tests/`.
- **Check before merging** (the "run the game" rule):
  1. `godot --headless --path . --import` twice (the first run on a fresh checkout may crash on exit; known Godot 4.8 bug).
  2. `godot --headless --path . --check-only --script res://scripts/<file>.gd` for each changed script.
  3. `godot --headless --path . --script res://tests/run_tests.gd`: all PASS, exit 0.
  4. Run the game in a window (`godot --path .`) and look at it. `godot --path . --script res://tools/shots.gd -- <dir> <label>` takes five fixed views and prints brightness numbers and fps. Screenshot it for the user when they need to see it.
- Reach autoloads through `Game.items()`, `Game.inventory()`, `Game.vitals()` (scripts/game.gd), never by their bare names (`ItemDB.x`): a bare name fails to compile under `--check-only` and in tool scripts, which compile before the autoloads exist.
- Known harmless log noise: an Effekseer `frame_pre_draw` disconnect error on `--check-only`, and "RID allocations ... leaked at exit" on shutdown.

## 3D models (Sculta)
- Models are made with Sculta (`sculta` CLI, installed globally from npm `sculta-3d`; repo github.com/wrong-nebula/sculta).
- Source scripts live in `assets/models/<name>.sculta`; exported `.glb` files sit next to it as `assets/models/<name>.glb`. Always commit the `.sculta` source with its `.glb`.
- Build: `sculta eval --out assets/models/<name>.glb --render <scratch>/<name>.png assets/models/<name>.sculta`. Look at the render and check the report (`WT=ok`, no defects) before saving.
- Sculta is Z-up, in metres; characters are ~1.8 m tall and face +y in the script. In Godot that front ends up on -Z (the scavenger's goggles); check facing after import.
