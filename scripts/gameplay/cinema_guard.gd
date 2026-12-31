extends Node
## Keeps every non-cinematic CanvasLayer hidden while a cinematic sequence (opening or
## ending) is playing. Cinematics hides all layers when a sequence starts, but gameplay
## UI (objective line, kiln prompt, progression block, newly created layers) can show
## itself again while the sequence runs. This guard watches Cinematics.is_active(), hides
## any gameplay layer that becomes visible again, and restores layers created during the
## sequence to visible once it ends (pre-existing layers are restored by Cinematics).

var _world: Node3D
var _cin: Node
var _active := false
var _existing := {}
var _new_visible: Array = []

static func install(world: Node3D) -> Node:
	if world == null:
		return null
	var script: Script = load("res://scripts/gameplay/cinema_guard.gd")
	var guard: Node = script.new()
	guard.name = "CinemaGuard"
	guard.set("_world", world)
	world.add_child(guard)
	return guard

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS

func _cinematics() -> Node:
	if _cin != null and is_instance_valid(_cin):
		return _cin
	if not is_inside_tree():
		return null
	var n: Node = null
	if _world != null and is_instance_valid(_world):
		n = _world.find_child("Cinematics", true, false)
	if n == null:
		n = get_tree().root.find_child("Cinematics", true, false)
	if n != null and n.has_method("is_active"):
		_cin = n
	return _cin

func _gameplay_layers() -> Array:
	var out: Array = []
	if not is_inside_tree():
		return out
	for n in get_tree().root.find_children("*", "CanvasLayer", true, false):
		var layer := n as CanvasLayer
		if layer == null or not is_instance_valid(layer) or layer.is_queued_for_deletion():
			continue
		if _cin != null and (_cin == layer or _cin.is_ancestor_of(layer)):
			continue
		out.append(layer)
	return out

func _process(_delta: float) -> void:
	var cin := _cinematics()
	if cin == null:
		return
	var active := bool(cin.call("is_active"))
	if active and not _active:
		_active = true
		_existing.clear()
		_new_visible.clear()
		for layer in _gameplay_layers():
			_existing[layer] = true
	elif not active and _active:
		_active = false
		for layer in _new_visible:
			if layer != null and is_instance_valid(layer) and layer is CanvasLayer and not (layer as CanvasLayer).is_queued_for_deletion():
				(layer as CanvasLayer).visible = true
		_new_visible.clear()
		_existing.clear()
	if not active:
		return
	for layer in _gameplay_layers():
		if layer.visible:
			if not _existing.has(layer) and not _new_visible.has(layer):
				_new_visible.append(layer)
			layer.visible = false
