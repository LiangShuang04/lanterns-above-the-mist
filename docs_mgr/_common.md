# Enemies team, milestone 3, asset phase: one new ORIGINAL sci-fi enemy (model + VFX + data + preview)

Setting: "The Rust Flats", post-apocalyptic + sci-fi, a ruined rail depot (switchyard, platforms, signal towers, turntable stub). An orbital mind called SEXTANT has started rebuilding old machines as its hands. Tone: grim, rusty, dusty, with cold sci-fi light (cyan/white status lamps, arc sparks) against warm rust.
Originality checked (manager, web): avoid anything that reads as ARC Raiders drones, Doom mecha-zombies (arm cannons), System Shock maintenance bots, Fallout ghouls, Guns of Eschaton's turntable train boss. Your design below is original; keep it that way: no names, logos or shapes from existing games/films.

You build ONLY the assets for your enemy in this phase. The AI/behaviour comes in a later phase (on LimboAI), so do NOT touch scripts/enemies/enemy.gd, spawner.gd, navigation.gd, data/enemies.json, tests/*, project.godot or anything outside the files listed for you.

## Common rules
- Sculta (read CLAUDE.md "3D models"): Z-up metres, the front faces +y in the script. Build: `sculta eval --scene --out assets/models/enemy_<id>.glb --render <your worktree>/renders/<id>.png assets/models/enemy_<id>.sculta`. Every part must report WT=ok and NM=0; fix any defect. Look at the existing assets/models/enemy_hulk.sculta and enemy_humanoid.sculta for the style: lofted organic shapes, bevelled plates, mat("name", color=..., metallic=..., roughness=...) per material. Material names matter (the game picks shading by name): use names containing rust/metal/plate, cloth, leather/strap, skin/sinew, bone, lens/eyes, and `emit_<colour>` for glowing parts (e.g. emit_cyan, emit_red, emit_amber).
- Every articulated part is its own top-level named variable with an explicit `pivot((x,y,z))` at its joint, exactly like the existing enemies. Required part names are listed in your task. Always include a part named `weak_point` (the glowing weak spot, a separate small mesh at its true location) so the game can find it.
- Silhouette first: it must be recognisable as a black shape at 20 m and must not look like a human in a coat. Big readable primary forms, then secondary detail (plates, cables, bolts, lamps, dents).
- Triangle budget: listed in your task. Report the count.
- VFX: Godot built-ins only (GPUParticles3D + ParticleProcessMaterial, OmniLight3D, MeshInstance3D with StandardMaterial3D emission, Tween). No new addons. No camera shake of any kind (the user banned it).
- GDScript: typed, Godot 4.8. Reach autoloads only via Game.*(). Every script must pass `godot --headless --path . --check-only --script res://<file>`.

## Files you own (and only these)
- assets/models/enemy_<id>.sculta and assets/models/enemy_<id>.glb
- scripts/enemies/vfx/<id>_fx.gd  (class_name <Id>Fx, extends RefCounted, static functions only)
- scripts/enemies/preview/<id>_preview.gd  (extends SceneTree)
- data/enemy_types/<id>.json
- renders/ (your scratch renders, not shipped)

## Interfaces
`scripts/enemies/vfx/<id>_fx.gd`:
```
class_name <Id>Fx
extends RefCounted
static func death(parent: Node3D, at: Transform3D) -> Node3D      # one-shot death effect added under parent; frees itself after <= 2.5 s
static func telegraph(model: Node3D, attack: String, duration: float) -> Node3D  # visible warning for `attack` (one of the attack names in your JSON), attached to the model, lasts `duration` then frees itself
static func weak_point_glow(model: Node3D, exposed: bool) -> void  # brighten/dim the model's `weak_point` part (find_child("weak_point"))
static func hit_spark(parent: Node3D, point: Vector3, on_weak_point: bool) -> Node3D  # small impact effect; brighter/bigger on the weak point; frees itself <= 0.6 s
```
Each effect must cost little: <= 64 particles per emitter, one_shot where it is a burst, lights with short range and a fade, no per-frame scripts left running after it frees.

`data/enemy_types/<id>.json` (one object; same fields as one entry of data/enemies.json, plus the new ones):
```
{"id": "<id>", "name": "...", "faction": "construct"|"beast"|"raider"|"ghoul", "tier": 1-4, "behaviour": "<see task>",
 "description": "one or two original sentences", "health": n, "damage": n, "move_speed": n, "sight_range": n,
 "attack_range": n, "attack_cooldown": s, "windup": s, "pack_size": [min,max],
 "spawn": {"groups": n, "where": ["ruin"|"car"|"open"]},
 "body": {"build": "<id>", "height": metres, "color": "#rrggbb", "accent": "#rrggbb", "features": ["..."]},
 "loot": [{"id": "<an existing id from data/items.json>", "chance": 0-1, "count": [a,b]}],
 "weak_point": {"part": "weak_point", "multiplier": 1.5-3.0, "exposed": "always"|"after:<attack>"|"phase:<n>"},
 "attacks": [{"name": "...", "windup": s, "active": s, "recover": s, "damage": n, "range": m, "telegraph": "what the player sees and hears before it lands", "counter": "how a skilled player beats it"}],
 "death_fx": "<id>"}
```
Loot ids must exist in data/items.json (check with rg). Windups 0.35-1.5 s so every attack is readable and dodgeable.

`scripts/enemies/preview/<id>_preview.gd` (extends SceneTree): builds a small lit scene by itself (WorldEnvironment with a ProceduralSkyMaterial, a DirectionalLight3D with shadows, a 20x20 m ground plane in dusty brown), instantiates assets/models/enemy_<id>.glb, a Camera3D 3/4 front view framing the whole enemy. It then: waits ~30 frames, saves `<dir>/<id>_idle.png`; calls telegraph() for the first attack, waits half its duration, saves `<id>_telegraph.png`; calls weak_point_glow(model, true) and saves `<id>_weak.png` from a camera angle where the weak point is visible; calls death() and saves `<id>_death.png` 0.25 s later; then quits(0). `<dir>` = the first user arg not starting with "-" (default user://preview). When `DisplayServer.get_name() == "headless"` it skips the PNG saves (headless cannot render) but still runs every call and prints "PREVIEW OK <id>" so the code path is exercised. You cannot open windows; your manager runs it windowed and looks.

## Check (all must pass, then write REPORT.md and say DONE)
1. `godot --headless --path . --import` twice.
2. `sculta eval --scene ...` as above: every part WT=ok NM=0; triangle count within budget; required part names present (rg "pivot" in your .sculta).
3. `godot --headless --path . --check-only --script res://scripts/enemies/vfx/<id>_fx.gd` and the same for the preview script: no errors (the Effekseer frame_pre_draw message is known noise).
4. `godot --headless --path . --script res://scripts/enemies/preview/<id>_preview.gd` prints "PREVIEW OK <id>" and exits 0, no SCRIPT ERROR lines.
5. `python3 -c "import json;json.load(open('data/enemy_types/<id>.json'))"` is not allowed in your shell, so instead check the JSON with `godot --headless --path . --check-only` is not enough: open it with `cat` and verify by eye, and make the preview script also load and parse it (JSON.parse_string) and print its attack names.
6. `godot --headless --path . --script res://tests/test_enemies.gd` still passes (you changed no game code, so it must).
REPORT.md: files, part list with pivots, triangle count, attacks with windups, weak point, what each FX looks like, check output, and anything not done.
