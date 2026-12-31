class_name ScreenBackdrop
extends RefCounted
## Keeps the HUD's competing text out of sight while a gameplay screen (insights, kiln) is
## open, and puts it back when the screen closes. Screens join the "gameplay_screen" group
## and call hold(self) on open, release(self) on close and watch(self) each frame while open.
## Hidden: the top banner, the controls hint, toasts, the story tracker, the radio line and
## the save note; the first-steps objective line checks is_open_for() itself.

const SCREEN_GROUP := "gameplay_screen"
const HUD_KEYS := ["banner", "hint", "toast_label", "tracker", "radio", "save_note"]

static var _held: Dictionary = {}
static var _saved: Dictionary = {}

## True while any gameplay screen in SCREEN_GROUP is visible.
static func is_open(tree: SceneTree) -> bool:
	if tree == null:
		return false
	for n in tree.get_nodes_in_group(SCREEN_GROUP):
		if n is CanvasLayer and is_instance_valid(n) and not n.is_queued_for_deletion() and (n as CanvasLayer).visible:
			return true
	return false

static func is_open_for(node: Node) -> bool:
	if node == null or not is_instance_valid(node) or not node.is_inside_tree():
		return false
	return is_open(node.get_tree())

## Starts keeping the HUD text hidden for this screen (idempotent).
static func hold(screen: Node) -> void:
	if screen == null or not is_instance_valid(screen):
		return
	var id := screen.get_instance_id()
	if not _held.has(id):
		if _held.is_empty():
			_save(screen)
		_held[id] = true
	watch(screen)
	_refresh_objective(screen)

## Stops holding the HUD text; restores it when the last screen lets go.
static func release(screen: Node) -> void:
	if screen == null or not is_instance_valid(screen):
		return
	var id := screen.get_instance_id()
	if not _held.has(id):
		return
	_held.erase(id)
	if _held.is_empty():
		_restore(screen)

## Per-frame guard: hides any HUD text that showed itself again while a screen is open.
static func watch(screen: Node) -> void:
	if screen == null or not is_instance_valid(screen) or not screen.is_inside_tree():
		return
	var hud := _hud(screen)
	if hud == null:
		return
	for key in HUD_KEYS:
		var v: Variant = hud.get(key)
		if not (v is CanvasItem):
			continue
		var item := v as CanvasItem
		if not is_instance_valid(item):
			continue
		if key == "hint" or key == "toast_label":
			item.modulate.a = 0.0
		item.visible = false

static func _hud(screen: Node) -> Node:
	if not screen.is_inside_tree():
		return null
	var tree := screen.get_tree()
	if tree == null:
		return null
	var hud := tree.get_first_node_in_group("hud")
	return hud if hud != null and is_instance_valid(hud) else null

static func _save(screen: Node) -> void:
	_saved.clear()
	var parts := {}
	var hud := _hud(screen)
	if hud != null:
		for key in HUD_KEYS:
			var v: Variant = hud.get(key)
			if v is CanvasItem and is_instance_valid(v):
				var item := v as CanvasItem
				parts[key] = {"node": item, "visible": item.visible, "alpha": item.modulate.a}
	_saved["hud"] = parts

static func _restore(screen: Node) -> void:
	var parts: Dictionary = _saved.get("hud", {})
	for key in parts:
		var rec: Dictionary = parts[key]
		var v: Variant = rec.get("node")
		if not (v is CanvasItem) or not is_instance_valid(v):
			continue
		var item := v as CanvasItem
		var was_visible := bool(rec.get("visible", false))
		if key == "toast_label":
			# toasts raised while the screen was open fade out behind it; never replay one
			item.modulate.a = 0.0
			item.visible = true
		elif key == "hint":
			var alpha := float(rec.get("alpha", 1.0))
			var hud := _hud(screen)
			if hud != null and hud.get("_hint_t") != null and float(hud.get("_hint_t")) <= 0.0:
				alpha = 0.0
			item.modulate.a = alpha
			item.visible = was_visible
		elif key == "banner" or key == "radio" or key == "save_note":
			# these fade on their own; only bring one back while its tween still shows it
			item.visible = was_visible and item.modulate.a > 0.01
		else:
			item.visible = was_visible
	_saved.clear()
	_refresh_objective(screen)

static func _refresh_objective(screen: Node) -> void:
	if not screen.is_inside_tree():
		return
	var tree := screen.get_tree()
	if tree == null:
		return
	for n in tree.get_nodes_in_group("objective_line"):
		if n != null and is_instance_valid(n) and n.has_method("_update"):
			n.call("_update")
