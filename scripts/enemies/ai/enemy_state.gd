extends LimboState
## Generic LimboAI state that delegates enter/exit/update to the enemy agent.

var state_name := ""

func _setup() -> void:
	if state_name.is_empty():
		state_name = String(name)

func _enter() -> void:
	if agent:
		agent.call("_on_state_enter", state_name)

func _exit() -> void:
	if agent:
		agent.call("_on_state_exit", state_name)

func _update(delta: float) -> void:
	if agent:
		agent.call("_on_state_update", state_name, delta)
