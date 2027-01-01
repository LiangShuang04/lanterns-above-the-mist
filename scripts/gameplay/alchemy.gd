class_name Alchemy
extends UiScreen
## The kiln's refining screen (gp-alchemy): pick a recipe, feed it the herbs, then keep
## the fire inside the bright band by working the bellows (hold Left Mouse). How long the
## needle stays in the band decides the grade: crude, sound or sublime — a different, stronger
## pellet per grade (ids in data/items.json, recipe in data/recipes.json, output "<base>_crude").
## Also owns the pill effects: Marrowspring Pellets deepen the Signal (Progression.add_xp when
## the autoload exists), Emberheart Pellets stoke a short damage buff hooked onto
## PlayerCombat's hit_landed by duck typing. The world keeps running while the screen is open.

const PREFIX := "r_refine_"
const STATION := "campfire"  # the kiln is the campfire-class station: recipes_for(STATION) finds ours
const GRADE_AT := [0.38, 0.72]  # in-band fraction needed for sound / sublime
const PHASES := [[52.0, 74.0], [36.0, 58.0], [55.0, 82.0]]
const PHASE_TIME := 3.2
const STOKE_RATE := 30.0
const COOL_RATE := 15.0
const GUST_RANGE := Vector2(1.3, 2.6)  # seconds between gusts
const GUST_HEAT := Vector2(5.0, 12.0)  # how much a gust adds
## Pellet effects that live outside the item stats (the item schema has no field for these).
const PILL_XP := {
	"marrowspring_pill_crude": 30,
	"marrowspring_pill_sound": 65,
	"marrowspring_pill_sublime": 130,
}
const PILL_BUFF := {
	"emberheart_pill_crude": {"mult": 0.25, "seconds": 18.0},
	"emberheart_pill_sound": {"mult": 0.45, "seconds": 26.0},
	"emberheart_pill_sublime": {"mult": 0.7, "seconds": 36.0},
}

var world: Node3D
var running := false
var heat := 45.0
var phase := 0
var in_band := 0.0
var spent := 0.0
var recipe_id := ""
var buff_mult := 0.0
var buff_until := 0

var _stoking := false
var _pad_stoke := false
var _phase_left := 0.0
var _gust_left := 0.0
var _mouse_before := Input.MOUSE_MODE_VISIBLE
var _t := 0.0
var _prompt: Label
var _prompt_layer: CanvasLayer
var _list_box: VBoxContainer
var _game_box: VBoxContainer
var _heat_bar: HeatBar
var _phase_label: Label
var _result_label: Label
var _leave_button: Button
var _recipe_buttons: Dictionary = {}
var _using_pad := false

const PROMPT_KB := "[E]  Work the kiln"
const PROMPT_PAD := "[X]  Work the kiln"

func _init() -> void:
	layer = 7
	process_priority = 100

func _ready() -> void:
	add_to_group("ui_screen")
	add_to_group(ScreenBackdrop.SCREEN_GROUP)
	visible = false
	_build()
	Game.inventory().used.connect(_on_used)
	if Game.vitals().has_signal("died"):
		Game.vitals().died.connect(_on_died)

func _build() -> void:
	_build_base(Color(0.025, 0.018, 0.012, 0.85))
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	panel.custom_minimum_size = Vector2(470, 0)
	root.add_child(panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	panel.add_child(col)
	var title := UiTheme.label(col, 19)
	title.text = "Ninefold Kiln"
	var flavor := UiTheme.label(col, 12, Color(0.75, 0.68, 0.58))
	flavor.text = "The kiln's fire remembers every mistake. Feed it evenly."
	_list_box = VBoxContainer.new()
	col.add_child(_list_box)
	_game_box = VBoxContainer.new()
	_game_box.visible = false
	col.add_child(_game_box)
	_heat_bar = HeatBar.new()
	_heat_bar.custom_minimum_size = Vector2(0, 60)
	_game_box.add_child(_heat_bar)
	_phase_label = UiTheme.label(_game_box, 14)
	var hint := UiTheme.label(_game_box, 12, Color(0.75, 0.68, 0.58))
	hint.text = "Hold Left Mouse (or RB / RT on a pad) to work the bellows — keep the needle in the bright band."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_result_label = UiTheme.label(col, 14, Color(0.9, 0.86, 0.7))
	_leave_button = UiTheme.button(col, "Step away", close, Vector2(110, 30))
	_make_focusable(_leave_button)
	var esc := UiTheme.label(col, 12, Color(0.6, 0.55, 0.5))
	esc.text = "Esc / B — step away from the kiln"
	# the kiln prompt shows while this screen is closed, so it lives on its own layer
	var pl := CanvasLayer.new()
	pl.layer = 5
	pl.visible = false
	add_child(pl)
	_prompt_layer = pl
	_prompt = Label.new()
	_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt.anchor_left = 0.0
	_prompt.anchor_right = 1.0
	_prompt.anchor_top = 0.66
	_prompt.anchor_bottom = 0.66
	_prompt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_prompt.add_theme_font_size_override("font_size", 17)
	_prompt.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	_prompt.add_theme_constant_override("shadow_offset_y", 2)
	_prompt.visible = false
	pl.add_child(_prompt)

## The three kiln recipes, from the backend's Crafting when it exists, else from the file.
func _furnace_recipes() -> Array:
	var state := Game.state()
	if state:
		var c: Variant = state.get("crafting")
		if c != null and c.has_method("recipes_for"):
			var out := []
			for r in c.call("recipes_for", STATION):
				if str(r.get("id", "")).begins_with(PREFIX):
					out.append(r)
			return out
	var out2 := []
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/recipes.json"))
	if data is Array:
		for r in data:
			if r is Dictionary and str(r.get("id", "")).begins_with(PREFIX):
				r.unlocked = r.get("unlock", "") == "start"
				r.can_craft = _can_manual(r)
				out2.append(r)
	return out2

func _recipe(id: String) -> Dictionary:
	for r in _furnace_recipes():
		if str(r.get("id", "")) == id:
			return r
	return {}

func _can(r: Dictionary) -> bool:
	var state := Game.state()
	if state:
		var c: Variant = state.get("crafting")
		if c != null and c.has_method("can_craft"):
			return bool(c.call("can_craft", str(r.id), STATION))
	return _can_manual(r)

func _can_manual(r: Dictionary) -> bool:
	if str(r.get("unlock", "start")) != "start":
		return false
	var inv := Game.inventory()
	for i in r.inputs:
		if inv.count_of(str(i.id)) < int(i.count):
			return false
	return inv.room_for(str(r.output), int(r.get("output_count", 1))) > 0

func _why_not(r: Dictionary) -> String:
	var state := Game.state()
	if state:
		var c: Variant = state.get("crafting")
		if c != null and c.has_method("why_not"):
			return str(c.call("why_not", str(r.id), STATION))
	return "" if _can_manual(r) else "The herbs are not at hand"

## A recipe's display name: its crude output's name without the grade tag.
func _family(r: Dictionary) -> String:
	var n := str(Game.items().get_item(str(r.output)).get("name", str(r.output)))
	return n.replace(" (Crude)", "")

func _inputs_text(r: Dictionary) -> String:
	var parts := []
	for i in r.inputs:
		parts.append("%d %s" % [int(i.count), Game.items().get_item(str(i.id)).get("name", str(i.id))])
	return ", ".join(parts)

func _refresh() -> void:
	var keep := _focused_recipe_id()
	_recipe_buttons.clear()
	for c in _list_box.get_children():
		_list_box.remove_child(c)
		c.queue_free()
	for r in _furnace_recipes():
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		var text := UiTheme.label(row, 13)
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		text.text = "%s\n%s" % [_family(r), _inputs_text(r)]
		var b := UiTheme.button(row, "Refine", _start.bind(str(r.id)), Vector2(90, 30))
		b.name = "Refine_%s" % str(r.id)
		b.disabled = not _can(r)
		_make_focusable(b)
		_list_box.add_child(row)
		_recipe_buttons[str(r.id)] = b
	if _list_box.get_child_count() == 0:
		var l := UiTheme.label(_list_box, 13)
		l.text = "The kiln is cold and you know no foldings."
	if visible and not running:
		if keep == "" or not _focus_recipe(keep):
			focus_default()

static func focus_style() -> StyleBoxFlat:
	var s := UiTheme.box(Color(0, 0, 0, 0), UiTheme.WARM, 2, 6.0)
	s.draw_center = false
	return s

func _make_focusable(b: Button) -> void:
	b.focus_mode = Control.FOCUS_ALL
	b.add_theme_stylebox_override("focus", focus_style())
	b.mouse_entered.connect(func():
		if not b.disabled and b.focus_mode != Control.FOCUS_NONE and b.is_visible_in_tree():
			b.grab_focus()
	)

func _focused_recipe_id() -> String:
	if not is_inside_tree():
		return ""
	var fo := get_viewport().gui_get_focus_owner() as Button
	if fo == null:
		return ""
	for id in _recipe_buttons:
		if _recipe_buttons[id] == fo:
			return str(id)
	return ""

func _focus_recipe(id: String) -> bool:
	var b: Variant = _recipe_buttons.get(id)
	if b is Button and is_instance_valid(b) and not (b as Button).disabled and (b as Button).is_visible_in_tree():
		(b as Button).grab_focus()
		return get_viewport().gui_get_focus_owner() == b
	return false

## Initial focus for keyboard / pad: the first recipe that can be refined, else the
## Step away button.
func focus_default() -> bool:
	if not visible or running:
		return false
	for id in _recipe_buttons:
		if _focus_recipe(str(id)):
			return true
	if _leave_button != null and is_instance_valid(_leave_button) and _leave_button.is_visible_in_tree():
		_leave_button.grab_focus()
		return get_viewport().gui_get_focus_owner() == _leave_button
	return false

func _release_focus() -> void:
	if not is_inside_tree():
		return
	var fo := get_viewport().gui_get_focus_owner()
	if fo != null and (fo == root or root.is_ancestor_of(fo)):
		get_viewport().gui_release_focus()

func open() -> void:
	if visible or Gameplay.cinematic_active(self) or UiScreen.any_open(get_tree(), self) or Game.vitals().dead:
		return
	visible = true
	_pad_stoke = false
	_mouse_before = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	running = false
	_list_box.visible = true
	_game_box.visible = false
	_leave_button.visible = true
	_result_label.text = ""
	_refresh()
	focus_default()
	ScreenBackdrop.hold(self)
	Game.sfx("ui_open")

func close() -> void:
	if not visible:
		return
	if running:
		_abort("You step away; the fire dies")
	visible = false
	_pad_stoke = false
	ScreenBackdrop.release(self)
	_release_focus()
	Input.mouse_mode = _mouse_before
	Game.sfx("ui_close")

func _start(id: String) -> void:
	if running:
		return
	var r := _recipe(id)
	if r.is_empty():
		return
	var reason := _why_not(r)
	if reason != "":
		_result_label.text = reason
		Game.sfx("ui_error")
		return
	var inv := Game.inventory()
	for i in r.inputs:
		inv.remove(str(i.id), int(i.count))
	recipe_id = id
	running = true
	heat = 45.0
	phase = 0
	in_band = 0.0
	spent = 0.0
	_phase_left = PHASE_TIME
	_gust_left = randf_range(GUST_RANGE.x, GUST_RANGE.y)
	_stoking = false
	_pad_stoke = false
	_list_box.visible = false
	_game_box.visible = true
	_leave_button.visible = false
	_release_focus()
	_phase_label.text = "Fold 1 of %d" % PHASES.size()
	_result_label.text = ""
	Game.sfx("ui_click")

## Gives up the current run and puts the herbs back.
func _abort(msg := "") -> void:
	if not running:
		return
	running = false
	_pad_stoke = false
	var r := _recipe(recipe_id)
	if not r.is_empty():
		var inv := Game.inventory()
		var lost := 0
		for i in r.inputs:
			lost += int(i.count) - inv.add(str(i.id), int(i.count))
		if lost > 0:
			_toast("%d herb(s) were lost" % lost)
	recipe_id = ""
	_game_box.visible = false
	_list_box.visible = true
	_leave_button.visible = true
	if msg != "":
		_result_label.text = msg
	_refresh()
	if visible and not running:
		focus_default()

func _finish() -> void:
	running = false
	_pad_stoke = false
	var frac := in_band / maxf(spent, 0.001)
	var grade := grade_for(frac)
	var r := _recipe(recipe_id)
	recipe_id = ""
	var out := str(r.output).replace("_crude", "_" + grade)
	var n := Game.inventory().add(out, int(r.get("output_count", 1)))
	var what := str(Game.items().get_item(out).get("name", out))
	if n > 0:
		_result_label.text = "The kiln opens: %s" % what
		_toast("Refined: %s" % what)
		Game.sfx("equip")
	else:
		_result_label.text = "No room in the pack — the pellet crumbles to dust"
		Game.sfx("ui_error")
	_game_box.visible = false
	_list_box.visible = true
	_leave_button.visible = true
	_refresh()
	if visible and not running:
		focus_default()

## frac = share of the run spent inside the band.
static func grade_for(frac: float) -> String:
	if frac >= GRADE_AT[1]:
		return "sublime"
	if frac >= GRADE_AT[0]:
		return "sound"
	return "crude"

func _process(delta: float) -> void:
	if Gameplay.cinematic_active(self):
		return
	_t += delta
	if buff_mult > 0.0 and Time.get_ticks_msec() >= buff_until:
		buff_mult = 0.0
		_hook(false)
		_toast("The heart-fire settles")
	if visible:
		ScreenBackdrop.watch(self)
		if running:
			_tick(delta)
			if running and _far_or_dead():
				_abort("You step away; the fire dies")
			_heat_bar.heat = heat
			_heat_bar.phase = phase
			_heat_bar.queue_redraw()
		_idle_glow()
	else:
		_prompt_tick()

func _exit_tree() -> void:
	if visible:
		visible = false
		ScreenBackdrop.release(self)

func _tick(delta: float) -> void:
	_stoking = Input.is_action_pressed("attack") or _pad_stoke
	var band: Array = PHASES[phase]
	heat += (STOKE_RATE if _stoking else -COOL_RATE) * delta
	_gust_left -= delta
	if _gust_left <= 0.0:
		_gust_left = randf_range(GUST_RANGE.x, GUST_RANGE.y)
		heat += randf_range(GUST_HEAT.x, GUST_HEAT.y)
	heat = clampf(heat, 0.0, 100.0)
	spent += delta
	if heat >= float(band[0]) and heat <= float(band[1]):
		in_band += delta
	_phase_left -= delta
	if _phase_left <= 0.0:
		phase += 1
		if phase >= PHASES.size():
			_finish()
			return
		_phase_left = PHASE_TIME
		_phase_label.text = "Fold %d of %d" % [phase + 1, PHASES.size()]
	var f := _kiln()
	if f:
		f.call("set_heat", heat / 100.0)

func _idle_glow() -> void:
	var f := _kiln() as Node3D
	if f == null or world == null:
		return
	var player := world.get_node_or_null("Player") as Node3D
	if player == null or player.global_position.distance_squared_to(f.global_position) > 900.0:
		return  # the fire is only tended where it can be seen
	f.call("set_heat", 0.12 + 0.05 * sin(_t * 2.6))

func _far_or_dead() -> bool:
	if Game.vitals().dead:
		return true
	var player := world.get_node_or_null("Player") as Node3D if world else null
	var f := _kiln() as Node3D
	if player == null or f == null:
		return false
	return player.global_position.distance_to(f.global_position) > 4.6

func _kiln() -> Node:
	return get_tree().get_first_node_in_group("furnace") if is_inside_tree() else null

func _prompt_tick() -> void:
	var show := false
	if not Gameplay.cinematic_active(self) and not UiScreen.any_open(get_tree(), self) and not Game.vitals().dead:
		var f := _kiln() as Node3D
		var player := world.get_node_or_null("Player") as Node3D if world else null
		if f and player and player.global_position.distance_to(f.global_position) < 2.7:
			var hands := world.get_node_or_null("Player/Interactor")
			var holding: Variant = hands.get("target") if hands else null
			if holding == null:
				show = true
				_prompt.text = PROMPT_PAD if _using_pad else PROMPT_KB
				if Input.is_action_just_pressed("interact"):
					open()
					show = false
	_prompt.visible = show
	if _prompt_layer != null and is_instance_valid(_prompt_layer):
		_prompt_layer.visible = show

func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton or (event is InputEventJoypadMotion and absf((event as InputEventJoypadMotion).axis_value) > 0.5):
		_using_pad = true
	elif event is InputEventKey or event is InputEventMouseButton:
		_using_pad = false
	if event is InputEventJoypadMotion and (event as InputEventJoypadMotion).axis == JOY_AXIS_TRIGGER_RIGHT:
		_pad_stoke = visible and running and (event as InputEventJoypadMotion).axis_value > 0.5
	if not visible or not running:
		_pad_stoke = false

func _unhandled_input(event: InputEvent) -> void:
	if Gameplay.cinematic_active(self):
		return
	if visible and (event.is_action_pressed("ui_cancel") or (event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE)):
		close()
		get_viewport().set_input_as_handled()

func _on_died() -> void:
	if running:
		_abort("The fire dies untended")
	_pad_stoke = false
	if visible:
		visible = false
		ScreenBackdrop.release(self)
		_release_focus()
		Input.mouse_mode = _mouse_before

## --- pill effects ---------------------------------------------------------

func _on_used(item: Dictionary) -> void:
	var id := str(item.get("id", ""))
	if PILL_XP.has(id):
		var p := Gameplay.progression()
		if p and p.has_method("add_xp"):
			p.call("add_xp", int(PILL_XP[id]), "pill")
			_toast("The Signal deepens")
	elif PILL_BUFF.has(id):
		var def: Dictionary = PILL_BUFF[id]
		buff_mult = float(def.mult)
		buff_until = Time.get_ticks_msec() + int(float(def.seconds) * 1000.0)
		_hook(true)
		_toast("The heart-fire stokes")

func _hook(on: bool) -> void:
	var c := _combat()
	if c == null or not c.has_signal("hit_landed"):
		return
	if on and not c.is_connected("hit_landed", _on_hit):
		c.connect("hit_landed", _on_hit)
	elif not on and c.is_connected("hit_landed", _on_hit):
		c.disconnect("hit_landed", _on_hit)

func _combat() -> Node:
	if world == null or not is_instance_valid(world):
		return null
	return world.get_node_or_null("Player/PlayerCombat")

## While the Emberheart buff burns, every landed blow bites a little deeper.
func _on_hit(target: Node, point: Vector3, _kind: String) -> void:
	if buff_mult <= 0.0 or Time.get_ticks_msec() >= buff_until:
		return
	if target == null or not target.is_in_group("enemy") or not target.has_method("take_hit"):
		return
	var dmg := float(Game.inventory().equipped_item("weapon").get("stats", {}).get("damage", 5.0))
	target.call("take_hit", dmg * buff_mult, point)

func _toast(text: String) -> void:
	var hud := get_tree().get_first_node_in_group("hud") if is_inside_tree() else null
	if hud and hud.has_method("toast"):
		hud.call("toast", text)


class HeatBar extends Control:
	## The fire gauge: 0..100 with the three fold bands drawn on it and a needle for the heat.
	var heat := 45.0
	var phase := 0

	func _draw() -> void:
		var w := size.x
		var h := size.y
		draw_rect(Rect2(0, 0, w, h), Color(0.08, 0.06, 0.05, 0.9))
		for i in range(11):
			var x := w * i / 10.0
			draw_line(Vector2(x, h * 0.18), Vector2(x, h * 0.82), Color(1, 1, 1, 0.08), 1.0)
		for i in Alchemy.PHASES.size():
			var b: Array = Alchemy.PHASES[i]
			var lo := w * float(b[0]) / 100.0
			var hi := w * float(b[1]) / 100.0
			var col := Color(0.45, 0.85, 0.5, 0.5) if i == phase else Color(1, 1, 1, 0.06)
			draw_rect(Rect2(lo, h * 0.2, hi - lo, h * 0.6), col)
		var xh := w * heat / 100.0
		draw_line(Vector2(xh, 2), Vector2(xh, h - 2), Color(1.0, 0.82, 0.4), 3.0)
