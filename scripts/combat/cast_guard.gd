class_name CastGuard
extends RefCounted
## Shared "is a UI / dialogue / shop / menu / cinematic in the way?" check for combat pad input.
## Used by SpellCaster's LT technique modifier and SwordArts' pad path.

static func blocked(node: Node) -> bool:
	if node == null or not is_instance_valid(node) or not node.is_inside_tree():
		return true
	var tree := node.get_tree()
	if tree == null or tree.paused:
		return true
	var vp := node.get_viewport()
	if vp != null and vp.gui_get_focus_owner() != null:
		return true
	if Gameplay.cinematic_active(node):
		return true
	if UiScreen.any_open(tree, node):
		return true
	for n in tree.get_nodes_in_group("dialogue_ui"):
		if n is CanvasLayer and (n as CanvasLayer).visible and n.has_method("is_open") and bool(n.call("is_open")):
			return true
	for n in tree.get_nodes_in_group("shop_ui"):
		if n is CanvasLayer and (n as CanvasLayer).visible and n.has_method("is_open") and bool(n.call("is_open")):
			return true
	return false
