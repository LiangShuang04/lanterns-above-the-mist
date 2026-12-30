# Browser RPG — Working Rules

## Roles
- **Claude (lead):** plans, writes task specs, reviews, integrates and merges. Claude does not hand off judgment: every merge decision is Claude's.
- **Codex (Astra):** builds self-contained features, delegated through the Codex plugin (`codex:rescue` / codex-rescue agent).
- **opencode (content models):** generates game content only (items, enemies, dialogue, quests, names, flavor text). It never edits code.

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
3. **Check** — a concrete command or observable behavior that proves it works (e.g. `npm run build` passes and the player moves with arrow keys at `localhost:5173`).

## Parallel work
- Each parallel coding agent gets its **own git worktree** (`git worktree add ../rpg-<task> -b <task>`). No two agents share a working tree.

## Merging
- Nothing merges until Claude has **read the full diff** and **run the game** (`npm run build` + play it in the browser).
- Commit and merge only after the user has seen the result when they have asked to.

## Game design
- **Theme:** post-apocalyptic (ruins, wasteland, scavenging, mutants). All generated content must fit this tone.
- **Combat:** real-time action in the world (hit and dodge, no separate battle screen). Free movement, not grid-stepped.
- **View:** 3D, third-person camera following behind the player.

## Stack
- Three.js + TypeScript + Vite. `npm run dev` to play, `npm run build` to type-check and bundle.

## 3D models (Sculta)
- Models are made with Sculta (`sculta` CLI, installed globally from npm `sculta-3d`; repo github.com/wrong-nebula/sculta).
- Source scripts live in `assets/models/<name>.sculta`; exported `.glb` files go in `public/models/<name>.glb`. Always commit the `.sculta` source with its `.glb`.
- Build: `sculta eval --out public/models/<name>.glb --render <scratch>/<name>.png assets/models/<name>.sculta`. Look at the render and check the report (`WT=ok`, no defects) before saving.
- Sculta is Z-up, in metres; characters are ~1.8 m tall and face +y in the script.
