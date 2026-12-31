class_name TechniqueScrolls
extends Node
## Listens to the pack's `used` signal. A technique scroll (item id "scroll_<spell id>") teaches
## its spell through the Spells autoload and announces it with a toast. A scroll for a spell the
## player already knows is handed back, not consumed, and grants nothing (no qi, no re-learn).

const SCROLL_PREFIX := "scroll_"

static func attach(actor: Node) -> Node:
	if actor == null:
		return null
	var existing := actor.get_node_or_null("TechniqueScrolls")
	if existing:
		return existing
	var node := TechniqueScrolls.new()
	node.name = "TechniqueScrolls"
	actor.add_child(node)
	return node

func _ready() -> void:
	if not Game.inventory().used.is_connected(_on_used):
		Game.inventory().used.connect(_on_used)

func _on_used(item: Dictionary) -> void:
	var id := str(item.get("id", ""))
	if not id.begins_with(SCROLL_PREFIX):
		return
	var spell_id := id.substr(SCROLL_PREFIX.length())
	var s := Game.spells()
	if s == null or not s.spells.has(spell_id):
		return
	var spell_name := str(s.def(spell_id).get("name", spell_id))
	if s.known.has(spell_id):
		Game.inventory().add(id, 1)
		_toast("You already comprehend %s" % spell_name)
		return
	if s.learn(spell_id):
		_toast("Comprehended %s" % spell_name)

func _toast(text: String) -> void:
	var player := get_parent()
	var hands := player.get_node_or_null("Interactor") if player else null
	if hands and hands.has_method("show_toast"):
		hands.call("show_toast", text)