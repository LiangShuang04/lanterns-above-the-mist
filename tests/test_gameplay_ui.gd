extends SceneTree
## Gameplay UI tests (ProgressionHud, TraceScreen, SignalPopup):
## godot --headless --path . --script res://tests/test_gameplay_ui.gd
## The real Progression autoload is swapped out for a stand-in with the contract's
## interface (the way tests/test_ui.gd swaps GameState).

var failures := 0

const FAKE_PROGRESSION := """
extends Node
signal xp_gained(amount: int, source: String, at: Vector3)
signal tier_up(tier: int, points: int)
signal traces_changed
signal trace_fired(id: String, at: Vector3)
signal realm_changed(info: Dictionary)
var xp := 0
var tier := 0
var points := 0
var ranks := {}
var gate_ready := false
var data := {"max_tier": 10, "circuits": [
	{"id": "arc", "name": "Arc", "color": "#7fd4ff", "blurb": "Sharper strikes.", "traces": [
		{"id": "hammer_coil", "name": "Hammer Coil", "ranks": 3, "requires": [], "min_tier": 1, "text": "Every 5th blow that lands arcs to up to 3 enemies within 5 m for 12 damage."},
		{"id": "overvolt", "name": "Overvolt", "ranks": 2, "requires": ["hammer_coil"], "min_tier": 2, "text": "Hits arc to a second target and leave a faint lingering spark."},
		{"id": "static_lance", "name": "Static Lance", "ranks": 2, "requires": [], "min_tier": 2, "text": "Thrusts pierce further."},
		{"id": "storm_crown", "name": "Storm Crown", "ranks": 1, "requires": ["static_lance"], "min_tier": 5, "text": "Every third hit calls the storm down around you."}]},
	{"id": "scrounge", "name": "Scrounge", "color": "#e8b45a", "blurb": "Take more, carry more.", "traces": [
		{"id": "quick_pockets", "name": "Quick Pockets", "ranks": 2, "requires": [], "min_tier": 1, "text": "Loot snaps into the pack."},
		{"id": "scrap_sense", "name": "Scrap Sense", "ranks": 2, "requires": ["quick_pockets"], "min_tier": 2, "text": "Kills have a 10% chance per rank to leave a useful item behind."},
		{"id": "deep_pockets", "name": "Deep Pockets", "ranks": 2, "requires": [], "min_tier": 3, "text": "The pack holds double."},
		{"id": "cache_finder", "name": "Cache Finder", "ranks": 1, "requires": ["scrap_sense"], "min_tier": 4, "text": "Hidden caches mark themselves."}]},
	{"id": "marrow", "name": "Marrow", "color": "#d46a5a", "blurb": "Stay standing.", "traces": [
		{"id": "clot", "name": "Clot", "ranks": 2, "requires": [], "min_tier": 1, "text": "Wounds seal faster."},
		{"id": "second_wind", "name": "Second Wind", "ranks": 2, "requires": ["clot"], "min_tier": 2, "text": "A near death gives ground."},
		{"id": "iron_gut", "name": "Iron Gut", "ranks": 2, "requires": [], "min_tier": 2, "text": "Radiation gnaws less."},
		{"id": "last_light", "name": "Last Light", "ranks": 1, "requires": ["second_wind"], "min_tier": 3, "text": "Falling under 30 health regrows 2 health a second for 6 s (90 s cooldown)."}]}]}

func realm_info() -> Dictionary:
	return {"name": "Mist Gatherer", "stage": maxi(1, tier), "ready_to_break": gate_ready}

func stage_name(t: int) -> String:
	return "Mist Gatherer · Stage %d" % t

func ready_to_break() -> bool:
	return gate_ready

func xp_for_tier(t: int) -> int:
	return 100 * t

func tier_progress() -> float:
	if tier >= int(data.max_tier):
		return 1.0
	var lo := xp_for_tier(tier)
	var hi := xp_for_tier(tier + 1)
	return clampf(float(xp - lo) / float(hi - lo), 0.0, 1.0)

func rank(id: String) -> int:
	return int(ranks.get(id, 0))

func trace(id: String) -> Dictionary:
	for c in data.circuits:
		for t in c.traces:
			if str(t.get("id", "")) == id:
				return t
	return {}

func can_buy(id: String) -> String:
	var t := trace(id)
	if t.is_empty():
		return "locked_tier"
	if rank(id) >= int(t.get("ranks", 1)):
		return "max_rank"
	if tier < int(t.get("min_tier", 1)):
		return "locked_tier"
	for r in t.get("requires", []):
		if rank(str(r)) == 0:
			return "needs:" + str(r)
	if points < 1:
		return "no_points"
	return ""

func buy(id: String) -> bool:
	if can_buy(id) != "":
		return false
	ranks[id] = rank(id) + 1
	points -= 1
	traces_changed.emit()
	return true

func reroute() -> int:
	var spent := 0
	for v in ranks.values():
		spent += int(v)
	ranks = {}
	points += spent
	traces_changed.emit()
	return spent
"""

## Stands in for the UI team's HUD (group "hud"): records banner_line and toast calls.
const FAKE_HUD := """
extends Node
var calls: Array = []
var toasts: Array = []
func banner_line(top: String, main: String) -> void:
	calls.append([top, main])
func toast(text: String) -> void:
	toasts.append(text)
"""

func _node(src: String, node_name: String) -> Node:
	var sc := GDScript.new()
	sc.source_code = src
	sc.reload()
	var n := Node.new()
	n.set_script(sc)
	n.name = node_name
	# the real autoload (once Progression lands) is swapped out so the stand-in gets its name
	var real := root.get_node_or_null(NodePath(node_name))
	if real:
		root.remove_child(real)
		real.queue_free()
	root.add_child(n)
	return n

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60.0).timeout.connect(func():
		push_error("Gameplay UI test suite timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await physics_frame
	await process_frame

func seconds(t: float) -> void:
	await create_timer(t, true).timeout
	await process_frame

func _key(code: Key) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = true
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	var up := e.duplicate()
	up.pressed = false
	Input.parse_input_event(up)
	Input.flush_buffered_events()

func _run() -> void:
	var prog := _node(FAKE_PROGRESSION, "Progression")
	var host := Node3D.new()
	root.add_child(host)
	var hud := load("res://scripts/gameplay/progression_hud.gd").new() as ProgressionHud
	host.add_child(hud)
	await frames(2)
	check(hud.visible and hud.prog == prog, "ProgressionHud builds with the stand-in Progression")
	check(hud.tier_label.text == "Mist Gatherer · Stage 1" and is_equal_approx(hud.bar.value, 0.0), "HUD starts at Mist Gatherer · Stage 1 with an empty bar")

	# ten kill gains: popups capped at six alive, merged +N counts up, bar tweens
	for i in 10:
		prog.xp += 20
		prog.xp_gained.emit(20, "kill", Vector3(float(i), 0.0, 0.0))
	await frames(2)
	check(hud.popups.size() == 6, "10 kill popups, at most 6 alive (%d)" % hud.popups.size())
	var kinds_ok := true
	for p in hud.popups:
		kinds_ok = kinds_ok and is_instance_valid(p) and p is Label3D and p.text == "+20 CULTIVATION" \
			and p.billboard == BaseMaterial3D.BILLBOARD_ENABLED and p.no_depth_test
	check(kinds_ok, "Popups are billboard Label3Ds reading '+20 CULTIVATION', no depth test")
	check(hud.popups[0].global_position.x == 4.0 and hud.popups[0].global_position.y >= 1.8,
		"Popups sit at the kill + 1.8 m up (oldest four were dropped)")
	check(hud.plus_label.text == "+200" and hud.plus_label.visible, "Quick gains merge into one counting label (+200)")
	check(hud.bar.value > 0.0 and hud.bar.value < 50.0, "Bar tweens toward the new progress (%.1f)" % hud.bar.value)
	await seconds(1.4)
	check(is_equal_approx(hud.bar.value, clampf(prog.tier_progress() * 100.0, 0.0, 100.0)),
		"Bar settles on tier progress (%.1f)" % hud.bar.value)
	check(not hud.plus_label.visible, "The merged +N label has faded away")

	# the bar and realm/stage label follow a changed stage curve
	prog.tier = 1
	prog.xp = 150
	prog.traces_changed.emit()
	await frames(2)
	check(is_equal_approx(hud.bar.value, 50.0) and hud.tier_label.text == "Mist Gatherer · Stage 1",
		"traces_changed refreshes the bar (50 %) and the realm/stage label")

	# a fresh merge of +20 and +30 shows +50
	prog.xp += 20
	prog.xp_gained.emit(20, "site", Vector3.INF)
	prog.xp += 30
	prog.xp_gained.emit(30, "job", Vector3.INF)
	await frames(2)
	check(hud.plus_label.visible and hud.plus_label.text == "+50", "Merged label counts up (+20 then +30 = +50)")
	await seconds(1.1)
	check(hud.plus_label.modulate.a < 0.05, "The merged label fades out")

	# tier_up: banner through the HUD, points tag, white-to-cyan flash
	var recorder := _node(FAKE_HUD, "FakeHud")
	recorder.add_to_group("hud")
	prog.tier = 2
	prog.points = 1
	prog.tier_up.emit(2, 1)
	await frames(2)
	check(recorder.calls.size() == 1 and recorder.calls[0][0] == "Mist Gatherer · Stage 2"
		and recorder.calls[0][1] == "Insight point ready — press K",
		"tier_up banners through the HUD's banner_line (%s)" % str(recorder.calls))
	check(hud.points_tag.visible and hud.points_tag.text == "+1 insight point [K]", "The '+1 insight point [K]' tag shows a point unspent")
	check(hud.tier_label.text == "Mist Gatherer · Stage 2", "The HUD block shows the realm name and stage")
	check(not hud.points_tag.get_global_rect().intersects(hud.plus_label.get_global_rect()), "Points tag and +N label do not overlap")
	await seconds(0.5)
	var fill := hud.bar.get_theme_stylebox("fill") as StyleBoxFlat
	check(fill != null and fill.bg_color.is_equal_approx(Color("#7fd4ff")), "The cultivation bar flashes white and settles jade")

	# trace_fired only toasts the three named traces
	prog.trace_fired.emit("last_light", Vector3.INF)
	await frames(2)
	check(recorder.toasts == ["Last Light"], "trace_fired toasts the trace name for last_light")
	prog.trace_fired.emit("hammer_coil", Vector3.INF)
	await frames(2)
	check(recorder.toasts.size() == 1, "Other insights do not toast (no spam)")

	# meditate has its own free key (no clash with interact) and the hint names it
	var meditate_key := ""
	if InputMap.has_action("meditate"):
		for e in InputMap.action_get_events("meditate"):
			if e is InputEventKey:
				var k := e as InputEventKey
				meditate_key = OS.get_keycode_string(int(k.physical_keycode) if k.physical_keycode != 0 else int(k.keycode))
				break
	var clash := ""
	for a in InputMap.get_actions():
		if str(a) == "meditate" or str(a).begins_with("ui_"):
			continue
		for e in InputMap.action_get_events(a):
			if e is InputEventKey:
				var k2 := e as InputEventKey
				var kc := int(k2.physical_keycode) if k2.physical_keycode != 0 else int(k2.keycode)
				if meditate_key != "" and OS.get_keycode_string(kc) == meditate_key:
					clash = str(a)
	check(meditate_key != "" and clash == "" and ProgressionHud.meditate_hint() == "Hold %s to meditate" % meditate_key,
		"meditate is bound to a free key (%s, clash: '%s') and the hint reads it from InputMap" % [meditate_key, clash])

	# meditate hint appears once when the gate is ready to break
	prog.set("gate_ready", true)
	prog.xp += 10
	prog.xp_gained.emit(10, "kill", Vector3.INF)
	await frames(2)
	var hint := ProgressionHud.meditate_hint()
	var hint_banners: Array = recorder.calls.filter(func(c): return c[1] == hint)
	var hint_toasts: Array = recorder.toasts.filter(func(t): return t == hint)
	check(hint_banners.size() == 1 and hint_banners[0][0] == "BREAKTHROUGH READY" and hint_toasts.size() == 1 and hint != "Hold ? to meditate",
		"ready_to_break shows the '%s' hint once" % hint)
	prog.xp += 10
	prog.xp_gained.emit(10, "kill", Vector3.INF)
	prog.traces_changed.emit()
	await frames(2)
	check(recorder.calls.filter(func(c): return c[1] == hint).size() == 1, "The meditate hint is not repeated")

	# realm_changed shows the story's breakthrough passage
	var passage := "It feels like waking very early and finding every breath already cool and sweet."
	prog.realm_changed.emit({"name": "Dew Gathering", "stage": 1, "stage_name": "Low", "breakthrough": passage})
	await frames(2)
	check(hud.breakthrough_label.visible and hud.breakthrough_label.text == passage, "realm_changed shows the breakthrough passage from realms.json")

	# The Trace screen opens on K with the mouse freed. Note: headless Godot holds
	# Input.mouse_mode at VISIBLE, so the free/restore round-trip is checked through the
	# mode the screen saves (_mouse_before); a windowed run confirms the live behaviour.
	var screen := load("res://scripts/gameplay/trace_screen.gd").new() as TraceScreen
	host.add_child(screen)
	await frames(2)
	check(not screen.visible and screen.prog == prog, "TraceScreen builds closed")
	_key(KEY_K)
	await frames(2)
	check(screen.visible, "K opens the Trace screen")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "Mouse freed while open")
	check(screen.columns.get_child_count() == 3 and screen.cards.size() == 12, "12 cards in 3 columns")
	var want := {"Arc": Color("#7fd4ff"), "Scrounge": Color("#e8b45a"), "Marrow": Color("#d46a5a")}
	var heads_ok := true
	for c in screen.columns.get_children():
		var l := c.get_child(0) as Label
		heads_ok = heads_ok and l != null and want.has(l.text) and l.get_theme_color("font_color").is_equal_approx(want[l.text])
	check(heads_ok, "Each column is headed by its circuit in its own colour")
	# nothing overflows at 1280x720: the panel fits the design area and every
	# card's name, lock reason and wrapped description sit inside the card
	root.size = Vector2i(1280, 720)
	await frames(2)
	var panel := screen.root.get_child(1) as Control
	var root_size := screen.root.size
	var panel_ok := panel != null and panel.position.x >= 0.0 and panel.position.y >= 0.0 \
		and panel.position.x + panel.size.x <= root_size.x + 0.5 and panel.position.y + panel.size.y <= root_size.y + 0.5
	var cards_ok := true
	var overflow := ""
	for card in screen.cards:
		var v := card.get_child(0) as VBoxContainer
		for lbl in v.get_children():
			if not lbl is Label or not lbl.visible:
				continue
			var r := Rect2(v.position + lbl.position, lbl.size)
			if r.position.x + r.size.x > card.size.x + 0.5 or r.position.y + r.size.y > card.size.y + 0.5:
				cards_ok = false
				overflow = "%s: %s %.1f > %.1f" % [card.name, (lbl as Label).text.left(20), r.end.y, card.size.y]
	check(panel_ok, "Insight panel fits inside 1280x720 (panel pos %s size %s root %s)" % [str(panel.position if panel else Vector2.ZERO), str(panel.size if panel else Vector2.ZERO), str(root_size)])
	check(cards_ok, "No insight card content overflows its card %s" % overflow)

	# Esc closes the screen and restores the mouse mode it saved when it opened
	var mouse_saved := screen._mouse_before
	_key(KEY_ESCAPE)
	await frames(2)
	check(not screen.visible, "Esc closes the Trace screen")
	check(Input.mouse_mode == mouse_saved, "Esc restores the mouse mode saved on open")

	# it does not open while another ui_screen is visible
	var blocker := CanvasLayer.new()
	blocker.add_to_group("ui_screen")
	root.add_child(blocker)
	_key(KEY_K)
	await frames(2)
	check(not screen.visible, "Won't open while another ui_screen is visible")
	blocker.visible = false
	_key(KEY_K)
	await frames(2)
	check(screen.visible, "Opens again once the other screen is gone")

	# the four lock reasons, in one state: tier 2, no points, quick_pockets maxed
	prog.ranks = {"quick_pockets": 2}
	prog.points = 0
	prog.traces_changed.emit()
	await frames(2)
	check(screen.reason_labels["overvolt"].text == "Needs Hammer Coil", "Locked reason: 'Needs Hammer Coil'")
	check(screen.reason_labels["storm_crown"].text == "Requires Mist Gatherer · Stage 5", "Locked reason: 'Requires Mist Gatherer · Stage 5'")
	check(screen.reason_labels["hammer_coil"].text == "No insight points", "Locked reason: 'No insight points'")
	check(screen.reason_labels["quick_pockets"].text == "Maxed", "A maxed card reads 'Maxed'")
	var ov := screen.find_child("Trace_overvolt", true, false) as Button
	check(ov != null and is_equal_approx(ov.modulate.a, 0.5), "Locked cards sit at 50 % alpha")
	var qp := screen.find_child("Trace_quick_pockets", true, false) as Button
	var qp_style := qp.get_theme_stylebox("normal") as StyleBoxFlat
	check(qp_style != null and qp_style.border_width_top == 2 and qp_style.border_color.is_equal_approx(Color("#e8b45a")),
		"A maxed card carries its circuit colour at 2 px")

	# clicking a buyable card buys it and the screen refreshes
	prog.points = 3
	prog.traces_changed.emit()
	await frames(2)
	check(prog.can_buy("hammer_coil") == "", "hammer_coil is buyable with points to spend")
	var card := screen.find_child("Trace_hammer_coil", true, false) as Button
	check(card != null and not card.disabled, "The buyable card is a live button")
	card.pressed.emit()
	await frames(2)
	check(prog.rank("hammer_coil") == 1 and prog.points == 2, "Clicking a buyable card buys one rank (points 3 -> 2)")
	check(screen.visible, "The screen stays open through the buy")
	var fresh := screen.find_child("Trace_hammer_coil", true, false) as Button
	var row := (fresh.get_child(0) as VBoxContainer).get_child(0) as HBoxContainer
	check(row != null and (row.get_child(1) as Label).text == "●○○", "The refreshed card shows its rank pips (●○○)")

	# Reroute refunds the spent ranks and toasts
	screen.reroute_button.pressed.emit()
	await frames(2)
	check(prog.ranks.is_empty() and prog.points == 5, "Insights reset clears the ranks and refunds the points (2 -> 5)")
	check("Insights reset" in recorder.toasts, "Reset Insights toasts 'Insights reset'")

	_key(KEY_ESCAPE)
	await frames(2)
	check(not screen.visible and Input.mouse_mode == screen._mouse_before, "Esc closes again with the mouse restored")

	# cultivation wording: no sci-fi/apocalypse terms in any player-facing string
	var banned := ["lattice", "signal", "trace", "tier", "reroute", "caps", "relay", "salvage", "camp", "mast"]
	var ui_texts: Array = [
		ProgressionHud.POPUP_TEXT, ProgressionHud.PLUS_TEXT, ProgressionHud.TAG_TEXT,
		ProgressionHud.TIER_LABEL, ProgressionHud.BANNER_TOP, ProgressionHud.BANNER_TOP_TIER,
		ProgressionHud.BANNER_MAIN, ProgressionHud.MEDITATE_TOP, ProgressionHud.MEDITATE_HINT,
		TraceScreen.TITLE, TraceScreen.TIER_LABEL, TraceScreen.SIGNAL_TEXT, TraceScreen.BTN_REROUTE,
		TraceScreen.BTN_CLOSE, TraceScreen.REROUTE_TOAST, TraceScreen.REASON_NO_POINTS,
		TraceScreen.REASON_MAXED, TraceScreen.REASON_TIER, TraceScreen.REASON_NEEDS, TraceScreen.STAGE_FALLBACK,
		RelayMast.PROMPT_AWAKEN, RelayMast.PROMPT_CURRENT,
		SalvageCache.PROMPT_LOCKED, SalvageCache.PROMPT_OPEN,
		Encounters.TOAST_CACHE_OPENED, Encounters.TOAST_BEACON_LIT,
		Encounters.BANNER_CAMP_CLEARED, Encounters.BANNER_DREAD_SITE, Encounters.BANNER_DREAD_CLEARED,
	]
	var enc_data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/encounters.json"))
	var prog_data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/progression.json"))
	var data_texts: Array = []
	for ring: Dictionary in enc_data.get("rings", []):
		data_texts.append(str(ring.get("name", "")))
	for enc: Dictionary in enc_data.get("encounters", []):
		if enc.has("name"):
			data_texts.append(str(enc.name))
	_collect_strings(prog_data, data_texts)
	var data_dirty: Array = []
	var ui_bad: Array = []
	for t in data_texts:
		var low := str(t).to_lower()
		for w in banned:
			if low.contains(w):
				data_dirty.append("%s in '%s'" % [w, str(t)])
	for t in ui_texts:
		var low := str(t).to_lower()
		for w in banned:
			if low.contains(w):
				ui_bad.append("%s in '%s'" % [w, str(t)])
	check(data_dirty.is_empty() and ui_bad.is_empty(), "No banned sci-fi terms in player-facing data or UI strings %s %s" % [str(data_dirty), str(ui_bad)])

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _collect_strings(v: Variant, out: Array) -> void:
	if v is String:
		out.append(v)
	elif v is Array:
		for e in v:
			_collect_strings(e, out)
	elif v is Dictionary:
		for k in v:
			_collect_strings(v[k], out)