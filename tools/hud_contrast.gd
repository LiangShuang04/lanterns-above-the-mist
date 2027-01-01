extends SceneTree
## Story 022 HUD contrast measurement over sunlit grass (windowed, not --headless):
##   godot --path . --script res://tools/hud_contrast.gd -- <out_dir>
## Takes a normal screenshot and a text-hidden screenshot at 1280x720 and 1920x1080,
## finds each target text's glyph pixels by the difference between the two, samples the
## background pixels right around them (within NEIGHBOUR_RADIUS px of a glyph) and checks
## WCAG relative-luminance contrast >= 4.5:1 between the text fill colour and every
## background pixel next to it. Prints PASS/FAIL per text and a RESULT line; exit 0 only
## if every target passes at both sizes.

const SIZES: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(1920, 1080)]
const MIN_CONTRAST := 4.5
const DIFF_THRESHOLD := 0.22
const NEIGHBOUR_RADIUS := 2

var _out := ""
var _failures := 0
var _checks := 0
var _main: Node3D
var _hud: Hud
var _player: CharacterBody3D
var _rig: Node3D

func _initialize() -> void:
	create_timer(180.0).timeout.connect(func():
		push_error("hud_contrast timed out")
		quit(1))
	call_deferred("_run")

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _check(cond: bool, line: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
	print("%s %s" % ["PASS" if cond else "FAIL", line])

func _hide_map_banners() -> void:
	var data: Node = _main.get_node_or_null("MapData")
	if data == null:
		return
	for part_name in ["travel", "discoveries"]:
		var part: Object = data.get(part_name)
		if part is Node:
			(part as Node).set_process(false)
			var b: Variant = part.get("banner")
			if b is CanvasItem:
				(b as CanvasItem).visible = false
				(b as CanvasItem).modulate.a = 0.0

func _shot() -> Image:
	await _frames(2)
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	img.convert(Image.FORMAT_RGBA8)
	return img

func _wcag_lum(c: Color) -> float:
	var lin := Color(clampf(c.r, 0.0, 1.0), clampf(c.g, 0.0, 1.0), clampf(c.b, 0.0, 1.0)).srgb_to_linear()
	return 0.2126 * lin.r + 0.7152 * lin.g + 0.0722 * lin.b

func _contrast(l1: float, l2: float) -> float:
	var hi := maxf(l1, l2)
	var lo := minf(l1, l2)
	return (hi + 0.05) / (lo + 0.05)

func _label_color(l: Label) -> Color:
	var c := l.get_theme_color("font_color")
	var m := l.modulate
	return Color(c.r * m.r, c.g * m.g, c.b * m.b, 1.0)

func _row_label(bar: Control) -> Label:
	if bar == null:
		return null
	var n: Node = bar.get_parent()
	while n != null and not (n is HBoxContainer):
		n = n.get_parent()
	if n == null:
		return null
	return (n as HBoxContainer).get_child(0) as Label

func _add_label(targets: Array, key: String, l: Label) -> void:
	if l == null or not is_instance_valid(l) or not l.is_visible_in_tree() or l.text.strip_edges() == "":
		return
	var r := l.get_global_rect()
	var f := l.get_theme_font("font")
	var fs := l.get_theme_font_size("font_size")
	var tw := f.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var al := l.horizontal_alignment
	var x := r.position.x
	if al == HORIZONTAL_ALIGNMENT_RIGHT:
		x = r.end.x - tw
	elif al == HORIZONTAL_ALIGNMENT_CENTER:
		x = r.position.x + (r.size.x - tw) * 0.5
	var text_rect := Rect2(Vector2(x, r.position.y), Vector2(minf(tw, r.size.x), r.size.y))
	targets.append({
		"key": key,
		"name": "%s '%s'" % [key, l.text],
		"kind": "label",
		"label": l,
		"rect": text_rect.grow(3.0),
		"color": _label_color(l),
	})

func _targets() -> Array:
	var targets: Array = []
	var realm_box: VBoxContainer = _hud.realm_box
	if realm_box != null and realm_box.is_visible_in_tree():
		_add_label(targets, "realm name", _hud.realm_label)
		_add_label(targets, "Stage", _hud.realm_stage)
	_add_label(targets, "HP label", _row_label(_hud.health_bar))
	_add_label(targets, "HP value", _hud.values[0])
	if _hud.qi_row != null and _hud.qi_row.is_visible_in_tree():
		_add_label(targets, "QI label", _row_label(_hud.qi_bar))
		_add_label(targets, "QI value", _hud.values[1])
	_add_label(targets, "weapon text", _hud.weapon_label)
	_add_label(targets, "armor text", _hud.armor_label)
	var hb: Hud.Hotbar = _hud.hotbar
	if hb != null and hb.visible:
		var s := _hud.root.scale.x
		var hb_pos := hb.get_global_rect().position
		for i in hb.slots.size():
			var d: Dictionary = hb.slots[i] if hb.slots[i] is Dictionary else {}
			if d.is_empty():
				continue
			var cost := float(d.get("qi_cost", 0.0))
			if cost <= 0.0:
				continue
			var sr := hb.slot_rect(i)
			var design := Rect2(hb_pos + sr.position * s + Vector2(Hud.SPELL_COST_X - 4.0, Hud.SPELL_COST_BASELINE - Hud.SPELL_COST_FONT - 3.0) * s,
				Vector2(Hud.SPELL_COST_W + 8.0, Hud.SPELL_COST_FONT + 9.0) * s)
			var col := Color(1.0, 0.62, 0.48) if hb.is_dimmed(i) else Hud.SPELL_COST_COLOR
			targets.append({
				"key": "spell cost %d" % (i + 1),
				"name": "spell cost %d '%s' %d" % [i + 1, str(d.get("name", "")), roundi(cost)],
				"kind": "cost",
				"label": null,
				"rect": design,
				"color": col,
			})
	return targets

func _measure(tag: String, t: Dictionary, a: Image, b: Image) -> void:
	var rect: Rect2 = t["rect"]
	var w_full := a.get_width()
	var h_full := a.get_height()
	var x0 := clampi(int(floor(rect.position.x)), 0, w_full - 1)
	var y0 := clampi(int(floor(rect.position.y)), 0, h_full - 1)
	var x1 := clampi(int(ceil(rect.end.x)), 1, w_full)
	var y1 := clampi(int(ceil(rect.end.y)), 1, h_full)
	var w := x1 - x0
	var h := y1 - y0
	if w <= 0 or h <= 0:
		_check(false, "%s %s: empty rect %s" % [tag, str(t["name"]), str(rect)])
		return
	var raw := PackedByteArray()
	raw.resize(w * h)
	for y in h:
		for x in w:
			var ca := a.get_pixel(x0 + x, y0 + y)
			var cb := b.get_pixel(x0 + x, y0 + y)
			var d := maxf(absf(ca.r - cb.r), maxf(absf(ca.g - cb.g), absf(ca.b - cb.b)))
			if d > DIFF_THRESHOLD:
				raw[y * w + x] = 1
	# Drop isolated diff pixels (animated grass or dither noise): a glyph stroke has
	# at least 3 differing pixels in its 5x5 neighbourhood.
	var glyph := PackedByteArray()
	glyph.resize(w * h)
	var glyph_count := 0
	for y in h:
		for x in w:
			if raw[y * w + x] == 0:
				continue
			var n := 0
			for dy in range(-2, 3):
				var ny := y + dy
				if ny < 0 or ny >= h:
					continue
				for dx in range(-2, 3):
					var nx := x + dx
					if nx >= 0 and nx < w and raw[ny * w + nx] == 1:
						n += 1
			if n >= 3:
				glyph[y * w + x] = 1
				glyph_count += 1
	var text_color: Color = t["color"]
	var lt := _wcag_lum(text_color)
	var worst := 999.0
	var best := 0.0
	var worst_lb := -1.0
	var worst_pos := Vector2i(-1, -1)
	var worst_col := Color.BLACK
	var sum_lb := 0.0
	var bg_count := 0
	for y in h:
		for x in w:
			if glyph[y * w + x] == 1:
				continue
			var near := false
			for dy in range(-NEIGHBOUR_RADIUS, NEIGHBOUR_RADIUS + 1):
				var ny := y + dy
				if ny < 0 or ny >= h:
					continue
				for dx in range(-NEIGHBOUR_RADIUS, NEIGHBOUR_RADIUS + 1):
					if dx == 0 and dy == 0:
						continue
					var nx := x + dx
					if nx >= 0 and nx < w and glyph[ny * w + nx] == 1:
						near = true
						break
				if near:
					break
			if not near:
				continue
			var lb := _wcag_lum(b.get_pixel(x0 + x, y0 + y))
			var cr := _contrast(lt, lb)
			bg_count += 1
			sum_lb += lb
			if cr < worst:
				worst = cr
				worst_lb = lb
				worst_pos = Vector2i(x0 + x, y0 + y)
				worst_col = b.get_pixel(x0 + x, y0 + y)
			if cr > best:
				best = cr
	var key: String = t["key"]
	var ok := glyph_count >= 4 and bg_count >= 4 and worst >= MIN_CONTRAST
	if glyph_count < 4:
		_check(false, "%s %-13s %s: no text pixels found in %s (glyphs %d)" % [tag, key, str(t["name"]), str(rect), glyph_count])
	elif bg_count < 4:
		_check(false, "%s %-13s %s: no background pixels around glyphs (glyphs %d)" % [tag, key, str(t["name"]), glyph_count])
	else:
		_check(ok, "%s %-13s %-34s contrast %5.2f:1 (worst bg L %.3f at %s %s, mean bg L %.3f; text L %.3f, glyph px %d)" % [
			tag, key, str(t["name"]), worst, worst_lb, str(worst_pos), str(worst_col), sum_lb / float(maxi(bg_count, 1)), lt, glyph_count])

func _grass_report(tag: String, targets: Array, img: Image) -> void:
	for t in targets:
		var rect: Rect2 = t["rect"]
		var x0 := clampi(int(floor(rect.position.x)), 0, img.get_width() - 1)
		var y0 := clampi(int(floor(rect.position.y)), 0, img.get_height() - 1)
		var x1 := clampi(int(ceil(rect.end.x)), 1, img.get_width())
		var y1 := clampi(int(ceil(rect.end.y)), 1, img.get_height())
		var sum_l := 0.0
		var max_l := 0.0
		var n := 0
		for y in range(y0, y1, 2):
			for x in range(x0, x1, 2):
				var l := _wcag_lum(img.get_pixel(x, y))
				sum_l += l
				max_l = maxf(max_l, l)
				n += 1
		var mean_l := sum_l / float(maxi(n, 1))
		var key: String = t["key"]
		_check(mean_l >= 0.10, "%s grass under %-13s is sunlit (mean L %.3f, max L %.3f)" % [tag, key, mean_l, max_l])

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	_out = args[0] if args.size() > 0 else "user://hud_contrast"
	DirAccess.make_dir_recursive_absolute(_out)
	root.size = SIZES[0]
	_main = load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(_main)
	current_scene = _main
	await _frames(60)
	for i in 900:
		if _main.get_node_or_null("HUD") != null and _main.get_node_or_null("Enemies") != null:
			break
		await process_frame
	await _frames(30)
	await create_timer(0.4).timeout
	var loading := _main.get_node_or_null("Loading")
	if loading != null and loading is Node:
		(loading as Node).queue_free()
	await _frames(3)
	_hud = _main.get_node_or_null("HUD") as Hud
	_player = _main.get_node_or_null("Player") as CharacterBody3D
	_rig = _main.get_node_or_null("Player/CameraRig") as Node3D
	if _hud == null or _player == null or _rig == null:
		push_error("hud_contrast: HUD, player or camera rig missing")
		quit(1)
		return
	var st := Game.state()
	if st != null:
		st.set_physics_process(false)
		st.set_process(false)
	for e in get_nodes_in_group("enemy"):
		e.set_physics_process(false)
		e.set_process(false)
	var weather: Node = _main.get_node_or_null("Weather")
	if weather != null and weather.has_method("force"):
		weather.call("force", 0.0)
	var dn: Node = _main.get_node_or_null("DayNight")
	if dn != null:
		dn.set("paused", true)
		if dn.has_method("set_hour"):
			dn.call("set_hour", 16.5)
	_hide_map_banners()
	Game.vitals().reset()
	Game.spells().reset()
	Game.inventory().unequip("weapon")
	Game.inventory().unequip("armor")
	_player.global_position = Vector3(0.0, 0.08, 0.0)
	_player.velocity = Vector3.ZERO
	_rig.set("yaw", 0.0)
	_rig.set("pitch", 0.0)
	var model := _player.get_node_or_null("Model") as Node3D
	if model != null:
		model.rotation.y = 0.0
	AudioServer.set_bus_mute(0, true)
	_hud._hint_t = 0.0
	_hud._hint_faded = true
	if _hud.hint != null:
		_hud.hint.visible = false
		_hud.hint.modulate.a = 0.0
	_hud.radio_wait = 99999.0
	if _hud.radio != null:
		_hud.radio.visible = false
		_hud.radio.modulate.a = 0.0
	if _hud.save_note != null:
		_hud.save_note.modulate.a = 0.0
	if _hud.crosshair != null:
		_hud.crosshair.visible = false
	if _hud.banner != null:
		_hud.banner.visible = false
	_hud._refresh_realm()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	await _frames(14)
	_hud._refresh_realm()
	_hud._sync_vitals_smear()
	_hud.set_process(false)
	await _frames(4)
	for sz in SIZES:
		var tag := "%dx%d" % [sz.x, sz.y]
		root.size = sz
		await _frames(14)
		_hud._refresh_realm()
		_hud._sync_vitals_smear()
		await _frames(2)
		var targets := _targets()
		_check(targets.size() >= 8, "%s found %d target texts: %s" % [tag, targets.size(), str(targets.map(func(t): return str(t["key"])))])
		var img_a := await _shot()
		img_a.save_png("%s/hud_contrast_%s.png" % [_out, tag])
		var saved_mod: Array = []
		for t in targets:
			if t["kind"] == "label":
				var l: Label = t["label"]
				saved_mod.append([l, l.modulate])
				var m := l.modulate
				m.a = 0.0
				l.modulate = m
		_hud.hotbar.draw_cost_text = false
		_hud.hotbar.queue_redraw()
		var img_b := await _shot()
		for pair in saved_mod:
			(pair[0] as Label).modulate = pair[1]
		_hud.hotbar.draw_cost_text = true
		_hud.hotbar.queue_redraw()
		await _frames(2)
		_hud.root.visible = false
		var img_c := await _shot()
		_hud.root.visible = true
		await _frames(2)
		_grass_report(tag, targets, img_c)
		for t in targets:
			_measure(tag, t, img_a, img_b)
	if _main != null and is_instance_valid(_main):
		_main.queue_free()
	await _frames(2)
	current_scene = null
	var ok := _failures == 0
	print("RESULT: %s (%d check(s), %d failure(s))" % ["PASS" if ok else "FAIL", _checks, _failures])
	quit(0 if ok else 1)
