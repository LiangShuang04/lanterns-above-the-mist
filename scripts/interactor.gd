class_name Interactor
extends Node
## Lives under the player. Finds the nearest pickup in reach and in front, rims it, shows
## "[E] Take ...", and on `interact` reaches for it (the player's hand IK, when the player has
## reach_for) and puts it in the pack. Also drops items back into the world.

const REACH := 1.9
const FRONT := -0.2  # dot(forward, to-item) must be above this: ahead or beside, not behind

signal picked(id: String, count: int)

var player: CharacterBody3D
var target: Pickup
var busy := false
var prompt: Label
var toast: Label
var _toast_t := 0.0
var _shown_target: Pickup
var _shown_room := -1
var _shown_count := -1

func _ready() -> void:
	# Own pause mode so the talk guard still runs while the player is frozen for a dialogue.
	process_mode = Node.PROCESS_MODE_PAUSABLE
	player = get_parent() as CharacterBody3D
	var hud := CanvasLayer.new()
	hud.layer = 5
	add_child(hud)
	var root := UiRoot.on(hud)
	prompt = _label(root, 0.62)
	toast = _label(root, 0.70)
	toast.modulate.a = 0.0
	var hint := player.get_node_or_null("CameraRig/HUD/Hint") as Label
	if hint and not "E to take" in hint.text:
		hint.text += " · E to take · Tab for pack"

func _label(hud: Control, y: float) -> Label:
	var l := Label.new()
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.anchor_left = 0.0
	l.anchor_right = 1.0
	l.anchor_top = y
	l.anchor_bottom = y
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", 17)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	l.add_theme_constant_override("shadow_offset_y", 2)
	hud.add_child(l)
	return l

func _physics_process(delta: float) -> void:
	if _blocked():
		_clear_target_and_prompt()
		return
	var best := _nearest()
	if best != target:
		if is_instance_valid(target):
			target.highlight(false)
		target = best
		if target:
			target.highlight(true)
	if Input.is_action_just_pressed("interact") and target and not busy:
		take(target)
	_update_prompt()
	if _toast_t > 0.0:
		_toast_t = maxf(0.0, _toast_t - delta)
		toast.modulate.a = clampf(_toast_t / 0.4, 0.0, 1.0)

func _blocked() -> bool:
	if _talk_open() or _is_dead():
		return true
	return player == null or not is_instance_valid(player) or not player.can_process()

func _is_dead() -> bool:
	if player == null or not is_instance_valid(player):
		return true
	if player.has_method("is_dead"):
		return bool(player.call("is_dead"))
	return Game.vitals() != null and Game.vitals().dead

func _clear_target_and_prompt() -> void:
	if is_instance_valid(target):
		target.highlight(false)
	target = null
	if _shown_target != null or _shown_room != -1 or _shown_count != -1 or (prompt != null and prompt.text != ""):
		_shown_target = null
		_shown_room = -1
		_shown_count = -1
		if prompt != null:
			prompt.text = ""

## True while a dialogue (or note) is open: E goes to the dialogue, nothing to pick up.
func _talk_open() -> bool:
	if not is_inside_tree():
		return false
	for n in get_tree().get_nodes_in_group("dialogue_ui"):
		if n is CanvasLayer and (n as CanvasLayer).visible and n.has_method("is_open") and bool(n.call("is_open")):
			return true
	return false

## The prompt text is rebuilt only when what it says changes (target, count, room).
func _update_prompt() -> void:
	var t: Pickup = target if target and not busy else null
	var room := Game.inventory().room_for(t.item_id, t.count) if t else -1
	var count := t.count if t else -1
	if t == _shown_target and room == _shown_room and count == _shown_count:
		return
	_shown_target = t
	_shown_room = room
	_shown_count = count
	if t == null:
		prompt.text = ""
		return
	var item := t.item
	var amount := " ×%d" % t.count if t.count > 1 else ""
	prompt.text = ("[E]  Take %s%s   %.1f kg" % [item.name, amount, float(item.weight) * t.count]) if room > 0 else ("%s: pack full" % item.name)


func _nearest() -> Pickup:
	var forward := Vector3.FORWARD
	var model := player.get_node_or_null("Model") as Node3D
	if model:
		forward = -model.global_basis.z
	var best: Pickup = null
	var best_d := REACH
	for n in get_tree().get_nodes_in_group("pickup"):
		var p := n as Pickup
		if p == null or p.is_queued_for_deletion():
			continue
		if not p.is_visible_in_tree():
			continue  # hidden loot (e.g. a chest still opening) is not targetable
		var to := p.global_position - player.global_position
		to.y = 0.0
		var d := to.length()
		if d >= best_d:
			continue
		if d > 0.4 and forward.dot(to / d) < FRONT:
			continue
		best = p
		best_d = d
	return best

## Reach (if the body can), then take as many as fit. Returns how many were taken.
func take(p: Pickup) -> int:
	if _talk_open() or _is_dead():
		return 0
	if p == null or not is_instance_valid(p) or not p.is_visible_in_tree():
		return 0
	busy = true
	if player.has_method("reach_for"):
		var arrived := [false]
		var done := func(): arrived[0] = true
		if player.has_signal("reached"):
			player.connect("reached", done, CONNECT_ONE_SHOT)
		player.call("reach_for", p.grab_point())
		var t := 0.0
		while not arrived[0] and t < 1.2:
			await get_tree().physics_frame
			t += get_physics_process_delta_time()
		if player.has_signal("reached") and player.is_connected("reached", done):
			player.disconnect("reached", done)
	var n := 0
	if is_instance_valid(p) and not p.is_queued_for_deletion():
		n = Game.inventory().add(p.item_id, p.count)
		if n > 0:
			show_toast("+%d  %s" % [n, p.item.name] if n > 1 else "+  %s" % p.item.name)
			Game.sfx("pickup", p.global_position)
			picked.emit(p.item_id, n)
			p.count -= n
			if p.count <= 0:
				p.remove_from_group("pickup")
				p.queue_free()
		else:
			show_toast(UiTheme.pick("pack_full", "Pack is full"))
			Game.sfx("ui_error")
	busy = false
	return n

## Puts items from a pack slot back on the ground in front of the player.
func drop(slot: int, count := -1) -> Pickup:
	var s := Game.inventory().take_slot(slot, count)
	if s.is_empty():
		return null
	var p := Pickup.create(s.id, s.count)
	player.get_parent().add_child(p)
	var forward := Vector3.FORWARD
	var model := player.get_node_or_null("Model") as Node3D
	if model:
		forward = -model.global_basis.z
	# in front, but on this side of a wall: never on top of it or inside it
	var space := player.get_world_3d().direct_space_state
	var waist := player.global_position + Vector3.UP * 0.5
	var reach := 0.9
	var block := space.intersect_ray(PhysicsRayQueryParameters3D.create(waist, waist + forward * 1.2, 1, [player.get_rid()]))
	if block:
		reach = clampf(waist.distance_to(block.position) - 0.35, 0.0, 0.9)
	var at := player.global_position + forward * reach
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3.UP * 0.5, at + Vector3.DOWN * 2.0, 1, [player.get_rid()]))
	p.global_position = hit.position if hit else at
	p.rotation.y = randf() * TAU
	show_toast("Dropped %s" % p.item.get("name", s.id))
	Game.sfx("drop", p.global_position)
	return p

## Through the HUD's toast when there is a HUD, else on this node's own line.
func show_toast(text: String) -> void:
	var hud := get_tree().get_first_node_in_group("hud") if is_inside_tree() else null
	if hud and hud.has_method("toast"):
		hud.call("toast", text)
		return
	toast.text = text
	_toast_t = 2.0
	toast.modulate.a = 1.0
