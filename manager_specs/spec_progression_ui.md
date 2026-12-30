# TASK: Progression HUD + Trace screen — gameplay team, milestone 1b

Game: "The Rust Flats", post-apocalyptic + sci-fi action RPG (Godot 4.8, GDScript, 3D third person). The scavenger's salvaged neural lattice earns **Signal** (XP) from kills, sites and jobs; enough Signal raises the **Lattice Tier** (level) and gives **trace points**, spent on **Traces** (perks) in three **Circuits**: Arc (offense, colour #7fd4ff), Scrounge (loot, #e8b45a), Marrow (survival, #d46a5a). Original names; keep them exactly.

Library check (done by your manager): Godot has everything needed built in (CanvasLayer, Control containers, ProgressBar, Label3D billboard, Tween). Reuse the project's UI kit: `UiTheme` (scripts/ui/ui_theme.gd: colours BG/BORDER/WARM/TEXT/DIM, `UiTheme.theme()`, `label()`, `button()`, `bar()`, `box()`), `UiRoot.on(layer)` (scales the 1280×720 design area), `UiScreen` (scripts/ui/screen.gd: `_build_base`, group "ui_screen", `UiScreen.any_open()`). Read scripts/ui/journal.gd: your Trace screen opens/closes exactly like the Journal (real time, the world keeps running, mouse freed while open and restored after, Esc or the key closes it, not openable while another ui_screen is open).

## Another agent builds the autoload "Progression" (scripts/gameplay/progression.gd) in parallel. Code against this interface (reach it with `get_node_or_null("/root/Progression")`, never a bare name; if it is null, your nodes hide themselves and do nothing):
- signals: `xp_gained(amount: int, source: String, at: Vector3)` (at = Vector3.INF if not from a place), `tier_up(tier: int, points: int)`, `traces_changed`, `trace_fired(id: String, at: Vector3)`
- vars: `xp: int`, `tier: int`, `points: int`, `ranks: Dictionary`, `data: Dictionary` (parsed data/progression.json: `circuits[] {id, name, color, blurb, traces[] {id, name, ranks, requires[], min_tier, text}}`, `max_tier`)
- funcs: `xp_for_tier(t) -> int`, `tier_progress() -> float` (0..1), `rank(id) -> int`, `can_buy(id) -> String` ("" = ok, else "no_points" | "max_rank" | "locked_tier" | "needs:<trace id>"), `buy(id) -> bool`, `reroute() -> int` (free respec), `trace(id) -> Dictionary`.
For your own tests, write a small stand-in Node with that interface in your test file and add it as /root/Progression when the real one is missing (if the real one exists, use it).

## Files
Create:
- `scripts/gameplay/progression_hud.gd` — `class_name ProgressionHud extends CanvasLayer` (layer 5, like the HUD).
- `scripts/gameplay/trace_screen.gd` — `class_name TraceScreen extends UiScreen` (layer 7, like the Journal).
- `scripts/gameplay/signal_popup.gd` — the floating world text (Label3D).
- `tests/test_gameplay_ui.gd` — your tests (pattern of tests/test_ui.gd: extends SceneTree, `check()`, `Result: N failure(s)`, `quit(0 if failures == 0 else 1)`, a timeout).
Must NOT touch: anything else. Not scripts/ui/* (UI team), not world.gd or project.godot (the core agent adds the hook `Gameplay.install(world)`, which does `world.add_child(load("res://scripts/gameplay/progression_hud.gd").new())` and the same for trace_screen.gd; the input action `perks` = K is added by the core agent; until it exists in your worktree, also accept physical key K directly in `_unhandled_input`).

## ProgressionHud (what the player sees while playing)
- A compact **Signal block** directly UNDER the existing vitals panel (left side; read `_panel()` / `_build_vitals()` in scripts/ui/hud.gd to find its size and anchors, and do not overlap it, the compass, the toast line at 70 % height, the quest tracker or the hint line at the bottom). Contents: a small label `TIER 3` (WARM, 13 px) and a thin bar (150×6, fill #7fd4ff) for `tier_progress()`, plus a dim `+1 TRACE [K]` tag when `points > 0` (pulses its alpha 0.6↔1.0 slowly, so the player notices without it being loud).
- On `xp_gained`: the bar tweens to the new value (0.35 s); a small `+20` label (cyan) rises 12 px next to the bar and fades (0.9 s). Several gains in quick succession merge into one label that counts up (no stack of overlapping labels).
- On `xp_gained` with a finite `at` (kills): spawn a **SignalPopup** in the 3D world at `at + Vector3.UP * 1.8`: Label3D, billboard, no depth test, font size 48, pixel_size 0.004, outline, text `+20 SIGNAL`, cyan; rises 0.8 m and fades over 1.1 s, then frees itself. At most 6 alive at once (reuse or drop the oldest).
- On `tier_up`: if the HUD (group "hud") has `banner_line(top, main)`, call `banner_line("LATTICE TIER %d" % tier, "Trace point ready — press K")`; also flash the Signal bar white→cyan (0.4 s). `Game.sfx("ui_open")` (no new sound events). No camera shake, ever.
- On `trace_fired(id, at)`: if the HUD has `toast(text)`, toast the trace name (e.g. "Last Light") — only for last_light, clot and overvolt (not for every kill effect, it would spam).
- Hide the whole block while any ui_screen is open? No: keep it visible (it's small) but hide it when the HUD itself is hidden (`hud.visible`).
- Performance: no per-frame allocations; `_process` only for the pulse; signals drive everything else.

## TraceScreen (key K, "perks" action)
- Panel ~860×520 centred, title "Lattice" (22 px, WARM) and on the right "Tier 4 · 2 trace points" plus a `Reroute` button (free respec: calls `reroute()`, toasts "Traces rerouted") and `Close`.
- Below the title: a Signal bar for the tier with `230 / 399 Signal` text.
- Three columns, one per circuit, header in the circuit colour (name 18 px + blurb 13 px DIM). Each column is the 4 traces top to bottom joined by a thin vertical line (2 px, the circuit colour when the upper trace is owned, DIM otherwise).
- Each trace is a button-like card (~240×78): name (15 px), rank pips (filled ● / empty ○ for each rank), the text (12 px, autowrap). States and styles: owned-max (circuit colour border 2 px, bright), owned-partial, buyable (WARM border, subtle pulse), locked (DIM text, 50 % alpha) with the reason under the name in 11 px: "Needs Hammer Coil", "Tier 5", "No trace points", "Maxed". Use `UiTheme.box()` for the card styles.
- Click a buyable card → `buy(id)`; on success `Game.sfx("equip")`, the card plays a short brighten tween, the whole screen refreshes from `traces_changed`. Click a locked card → `Game.sfx("ui_error")`.
- Mouse hover on a card shows nothing extra (the text is already there).
- Opening: `Game.sfx("ui_open")`; closing `Game.sfx("ui_close")`.
- Works at 1280×720 and scales via UiRoot at 4K.

## Check (paste outputs in REPORT.md)
1. `godot --headless --path . --import` twice.
2. `--check-only` clean for each of your three scripts.
3. `godot --headless --path . --script res://tests/test_gameplay_ui.gd` → all PASS, exit 0. Test at least: HUD builds with the stand-in; xp_gained updates the bar value and spawns ≤ 6 popups when emitted 10 times with a finite `at`; merged +N label shows the summed amount; tier_up calls the HUD banner (use a fake node in group "hud" with banner_line that records calls); TraceScreen opens on the `perks` action / K, shows 12 cards in 3 columns, a buyable card click calls buy() and refreshes; a locked card shows the right reason text for each of the 4 reasons; Reroute calls reroute(); Esc closes and restores the mouse mode; the screen will not open while another ui_screen is visible.
4. `godot --headless --path . --script res://tests/run_tests.gd` and every other tests/test_*.gd still pass.
5. Your manager will look at it in a window (you can't); make sure nothing overlaps at 1280×720.
Write REPORT.md (files + functions, test output, what is not done). Then say DONE.
