class_name Pool
extends Node
## Object pooling: a fixed set of nodes made once and handed out in turn, so nothing is
## created or freed while playing (footsteps now; hits, sparks and enemies later).
## make: a Callable returning a new node. Taking from a full pool reuses the oldest.

var items: Array[Node] = []
var next := 0

func _init(make: Callable, size: int) -> void:
	for i in size:
		var n: Node = make.call()
		items.append(n)
		add_child(n)

func take() -> Node:
	var n := items[next]
	next = (next + 1) % items.size()
	return n
