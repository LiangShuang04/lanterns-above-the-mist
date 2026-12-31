class_name Gameplay
## Static entry points for the progression core (autoload "Progression").
## Other systems reach the multipliers through Gameplay.mult(stat), which always works
## even when the autoload is missing (returns 1.0).

static func progression() -> Node:
	var loop := Engine.get_main_loop()
	if loop == null or not (loop is SceneTree):
		return null
	return (loop as SceneTree).root.get_node_or_null("Progression")

static func mult(stat: String) -> float:
	var p := progression()
	if p == null:
		return 1.0
	return float(p.call("mult", stat))

## True while the opening or ending cinematic plays. Gameplay UI uses this to stay hidden
## (the cinematic hides layers once at the start; layers that poll or are built later must
## check this too).
static func cinematic_active(node: Node) -> bool:
	if node == null or not is_instance_valid(node) or not node.is_inside_tree():
		return false
	var tree := node.get_tree()
	if tree == null:
		return false
	for n in tree.root.find_children("Cinematics", "", true, false):
		if n is Cinematics:
			return (n as Cinematics).is_active()
	return false

## World hook (called from world.gd right after the Spawner): hands the world to
## Progression and adds the HUD / insights screen scripts when they exist.
static func install(world: Node3D) -> void:
	var p := progression()
	if p and world:
		p.call("attach_world", world)
	if world == null:
		return
	var herbs_path := "res://scripts/gameplay/herbs.gd"
	if ResourceLoader.exists(herbs_path):
		var herbs: Script = load(herbs_path)
		if herbs:
			herbs.call("install", world)  # spirit herbs and the pill kiln (gp-alchemy)
	var encounters_path := "res://scripts/gameplay/encounters.gd"
	if ResourceLoader.exists(encounters_path):
		var encounters: Script = load(encounters_path)
		if encounters:
			encounters.call("spawn", world)
	var economy_path := "res://scripts/gameplay/economy.gd"
	if ResourceLoader.exists(economy_path):
		var economy: Script = load(economy_path)
		if economy:
			economy.call("install", world)  # graded beast cores where beasts fall (gp-economy)
	var springs_path := "res://scripts/gameplay/springs.gd"
	if ResourceLoader.exists(springs_path):
		var springs: Script = load(springs_path)
		if springs:
			springs.call("install", world)  # cultivating at spirit springs (gp-springs)
	for path in ["res://scripts/gameplay/progression_hud.gd", "res://scripts/gameplay/trace_screen.gd"]:
		if ResourceLoader.exists(path):
			var script: Script = load(path)
			if script:
				var node: Node = script.new()
				if node:
					world.add_child(node)
	var objective_path := "res://scripts/gameplay/objective_line.gd"
	if ResourceLoader.exists(objective_path):
		var objective_script: Script = load(objective_path)
		if objective_script:
			var objective: Node = objective_script.new()
			if objective:
				objective.name = "ObjectiveLine"
				world.add_child(objective)
	var guard_path := "res://scripts/gameplay/cinema_guard.gd"
	if ResourceLoader.exists(guard_path):
		var guard_script: Script = load(guard_path)
		if guard_script:
			guard_script.call("install", world)
