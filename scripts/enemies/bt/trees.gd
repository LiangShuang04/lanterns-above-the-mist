extends RefCounted
## Code factory for the behaviour trees used by the chase state (LimboAI).
## One tree per behaviour in data/enemies.json; no editor-authored .tres needed.

const CanFlee := preload("res://scripts/enemies/bt/tasks/can_flee.gd")
const DoFlee := preload("res://scripts/enemies/bt/tasks/do_flee.gd")
const IsThrowerClose := preload("res://scripts/enemies/bt/tasks/is_thrower_close.gd")
const DoRetreat := preload("res://scripts/enemies/bt/tasks/do_retreat.gd")
const CanAttack := preload("res://scripts/enemies/bt/tasks/can_attack.gd")
const DoAttack := preload("res://scripts/enemies/bt/tasks/do_attack.gd")
const ChasePlayer := preload("res://scripts/enemies/bt/tasks/chase_player.gd")
const FlankPlayer := preload("res://scripts/enemies/bt/tasks/flank_player.gd")

static func for_behaviour(behaviour: String) -> BehaviorTree:
	var tree := BehaviorTree.new()
	tree.description = "enemy chase/attack: %s" % behaviour
	var root := BTSelector.new()
	root.add_child(sequence([CanFlee.new(), DoFlee.new()]))
	if behaviour == "thrower":
		root.add_child(sequence([IsThrowerClose.new(), DoRetreat.new()]))
	root.add_child(sequence([CanAttack.new(), DoAttack.new()]))
	if behaviour in ["flanker", "pack"]:
		root.add_child(FlankPlayer.new())
	else:
		root.add_child(ChasePlayer.new())
	tree.set_root_task(root)
	return tree

static func sequence(tasks: Array) -> BTSequence:
	var seq := BTSequence.new()
	for task in tasks:
		seq.add_child(task)
	return seq
