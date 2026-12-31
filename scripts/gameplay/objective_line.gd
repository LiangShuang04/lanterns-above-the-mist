class_name ObjectiveLine
extends CanvasLayer
## The first ten minutes' onboarding objective line (gp-first10).
## Walks a fresh player through: first foe (with a weapon), first insight point, first
## pill, first sealed chest, first realm breakthrough, then hides.
## It does not add a second HUD column: when the release HUD is present the line is a
## label in the HUD's own root, anchored to the same top-right column as Hud.tracker
## (under the minimap) and slid under the story tracker while that is showing. The HUD
## keeps ownership of its tracker (test_ui's "no tracker without an active job" stays
## true); the first steps simply share the corner and never duplicate another panel.
## Reads only live state: Game.state().killed, Progression tier/realm, Inventory,
## Encounters.opened_caches. No wall clock, no saved state of its own.

const STEPS: Array[String] = [
	"Take up a weapon and fell a foe beyond the terrace",
	"Gather 100 cultivation for your first insight point (K)",
	"Gather spirit herbs and refine your first pill at the Ninefold Kiln",
	"Defeat a sealed chest's guardians and open it",
	"%s and break through to the next realm",
]
const MEDITATE_FALLBACK := "Hold M to meditate"
const TEXT_PREFIX := "◆  "
const POLL := 0.05
const LINE_HEIGHT := 46.0
const PAD_X := 22.0
const PAD_Y := 18.0
const LINE_WIDTH := 520.0
const DONE := 5

var label: Label
var line: Control
var fallback_layer: CanvasLayer
var step := 0
var _poll := 0.0
var _kill_seen := false
var _pill_seen := false
var _text := ""
var _attached_hud: Node
var _shown := false

func _init() -> void:
	layer = 5

func _ready() -> void:
	add_to_group("objective_line")
	_build_label()
	var inv := Game.inventory()
	if inv:
		if inv.has_signal("used") and not inv.used.is_connected(_on_used):
			inv.used.connect(_on_used)
		if inv.has_signal("changed") and not inv.changed.is_connected(_on_inv_changed):
			inv.changed.connect(_on_inv_changed)
	var prog := Gameplay.progression()
	if prog and prog.has_signal("xp_gained") and not prog.is_connected("xp_gained", _on_xp_gained):
		prog.xp_gained.connect(_on_xp_gained)
	_attach_hud()
	_update()

## The label sits in the HUD root, in the same anchored column as Hud.tracker; without
## the HUD it falls back to a small CanvasLayer of its own (headless/tool tests).
func _build_label() -> void:
	var hud := _find_hud()
	if hud:
		var root := hud.get("root") as Control
		var tracker := hud.get("tracker") as Control
		if root != null and tracker != null:
			label = UiTheme.label(root, 13, UiTheme.WARM)
			label.name = "FirstStepsLine"
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			label.mouse_filter = Control.MOUSE_FILTER_IGNORE
			label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.85))
			label.add_theme_constant_override("shadow_outline_size", 4)
			label.visible = false
			line = label
			_attached_hud = hud
			_copy_column(tracker)
			return
	var layer_node := CanvasLayer.new()
	layer_node.name = "FirstStepsLayer"
	layer_node.layer = 5
	add_child(layer_node)
	fallback_layer = layer_node
	var root := UiRoot.on(layer_node)
	var title := UiTheme.label(root, 14, UiTheme.WARM)
	title.text = "◆  First Steps"
	title.anchor_left = 0.0
	title.anchor_top = 0.0
	title.offset_left = PAD_X
	title.offset_top = PAD_Y
	title.offset_right = PAD_X + LINE_WIDTH
	title.offset_bottom = PAD_Y + 22.0
	title.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	title.add_theme_constant_override("shadow_outline_size", 4)
	label = UiTheme.label(root, 14, UiTheme.WARM)
	label.anchor_left = 0.0
	label.anchor_top = 0.0
	label.offset_left = PAD_X
	label.offset_top = PAD_Y + 22.0
	label.offset_right = PAD_X + LINE_WIDTH
	label.offset_bottom = PAD_Y + 84.0
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	label.add_theme_constant_override("shadow_outline_size", 4)
	label.visible = false
	line = label

func _find_hud() -> Node:
	if not is_inside_tree():
		return null
	var hud := get_tree().get_first_node_in_group("hud")
	if hud and is_instance_valid(hud) and hud.get("tracker") is Control and hud.get("root") is Control:
		return hud
	return null

## The HUD is created by GameUI.install() after Gameplay.install(): look again on the
## first polls until it appears, then move the line into the HUD column.
func _attach_hud() -> void:
	if _attached_hud != null:
		return
	var hud := _find_hud()
	if hud == null:
		return
	if fallback_layer != null and is_instance_valid(fallback_layer):
		fallback_layer.queue_free()
	fallback_layer = null
	_build_label()
	_attached_hud = hud

func _physics_process(delta: float) -> void:
	_poll -= delta
	if _poll <= 0.0:
		_poll = POLL
		if _attached_hud == null:
			_attach_hud()
		_update()

func current_step() -> int:
	return step

func current_step_text() -> String:
	return _text

## Alias kept for callers that read the line text as current_text().
func current_text() -> String:
	return _text

func is_showing() -> bool:
	return _shown

func is_done() -> bool:
	return step >= DONE

func _on_used(item: Dictionary) -> void:
	if str(item.get("id", "")).contains("_pill_"):
		_pill_seen = true
	_update()

func _on_inv_changed() -> void:
	if _has_pill_in_pack():
		_pill_seen = true
	_update()

func _on_xp_gained(_amount: int, source: String, _at: Vector3) -> void:
	if source == "kill":
		_kill_seen = true
	_update()

func _has_pill_in_pack() -> bool:
	var inv := Game.inventory()
	if inv == null:
		return false
	var slots_v: Variant = inv.get("slots")
	if not (slots_v is Array):
		return false
	for s in slots_v:
		if s is Dictionary and str((s as Dictionary).get("id", "")).contains("_pill_"):
			return true
	return false

func _done_flags() -> Array:
	var kill_done := _kill_seen
	var st := Game.state()
	if st:
		var killed_v: Variant = st.get("killed")
		if killed_v is Array and not (killed_v as Array).is_empty():
			kill_done = true
	var insight_done := false
	var realm_done := false
	var prog := Gameplay.progression()
	if prog:
		var tier_v: Variant = prog.get("tier")
		if tier_v != null and int(tier_v) >= 2:
			insight_done = true
		if prog.has_method("realm_info"):
			var info: Variant = prog.call("realm_info")
			if info is Dictionary and int((info as Dictionary).get("realm_index", 0)) >= 1:
				realm_done = true
	var pill_done := _pill_seen or _has_pill_in_pack()
	var chest_done := false
	var enc := get_parent().get_node_or_null("Encounters") if get_parent() else null
	if enc:
		var opened_v: Variant = enc.get("opened_caches")
		chest_done = opened_v is Array and not (opened_v as Array).is_empty()
	return [kill_done, insight_done, pill_done, chest_done, realm_done]

func _copy_column(tracker: Control) -> void:
	if label == null or tracker == null or not is_instance_valid(tracker):
		return
	label.anchor_left = tracker.anchor_left
	label.anchor_right = tracker.anchor_right
	label.offset_left = tracker.offset_left
	label.offset_right = tracker.offset_right

func _update() -> void:
	if Gameplay.cinematic_active(self) or ScreenBackdrop.is_open_for(self):
		_shown = false
		visible = false
		if label:
			label.visible = false
		if fallback_layer:
			fallback_layer.visible = false
		return
	# Only in a live run (the backend GameState attached to a world). UI-only setups with a
	# stand-in or unattached state keep the tracker purely for story jobs.
	var st_live := Game.state()
	var live_world: Variant = st_live.get("world") if st_live else null
	if not (live_world is Node) or not is_instance_valid(live_world):
		_shown = false
		visible = false
		if label:
			label.visible = false
		if fallback_layer:
			fallback_layer.visible = false
		return
	var flags := _done_flags()
	var s := 0
	while s < DONE and bool(flags[s]):
		s += 1
	step = s
	if s < DONE:
		var template := STEPS[s]
		if template.contains("%s"):
			var hint := ProgressionHud.meditate_hint()
			if not hint.contains(" to meditate"):
				hint = MEDITATE_FALLBACK
			_text = TEXT_PREFIX + (template % hint)
		else:
			_text = TEXT_PREFIX + template
	else:
		_text = ""
	if label:
		label.text = _text
		label.visible = s < DONE
	if _attached_hud != null and is_instance_valid(_attached_hud):
		var tracker_v: Variant = _attached_hud.get("tracker")
		if tracker_v is Control:
			var tracker: Control = tracker_v
			_copy_column(tracker)
			var top := tracker.offset_top
			if tracker.visible and label != null and label.get_parent() == tracker.get_parent():
				top += maxf(tracker.size.y, 0.0) + 2.0
			label.offset_top = top
			label.offset_bottom = top + LINE_HEIGHT
	if fallback_layer != null and is_instance_valid(fallback_layer):
		fallback_layer.visible = s < DONE
	_shown = s < DONE
	visible = s < DONE

## Player-facing strings, for the tone check in the test.
static func strings() -> Array:
	return STEPS.duplicate() + [MEDITATE_FALLBACK, TEXT_PREFIX, "First Steps"]
