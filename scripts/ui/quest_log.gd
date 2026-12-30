class_name QuestLog
## What the UI knows about quests: the definitions from data/quests.json, and each quest's
## state read from the backend (Game.state()) by duck typing, because the quest logic lives
## there. Every backend call is in this file, so the screens never depend on its shape.
##
## Consumed from Game.state(), whichever exists (first match wins):
##   quest_status(id) -> {state: "active"|"done"|"failed", step: int, progress: int}
##   a `quests` Dictionary: id -> the same shape ("status" accepted for "state")
##   a `quests` object like scripts/backend/quests.gd: active {id: {step, progress}}, done []
##   or active_quests() / done_quests() -> Array of ids, quest_step(id), quest_progress(id)
## Signals (any argument list; the first argument, if any, is the quest id):
##   quest_started, quest_updated, quest_done, quest_failed (optional)

const PATH := "res://data/quests.json"
const EVENTS := ["quest_started", "quest_updated", "quest_done", "quest_failed"]

static var _defs := {}
static var _order: Array[String] = []
## The quest the HUD tracker shows ("" = the latest active one).
static var tracked := ""
static var _latest := ""

static func defs() -> Dictionary:
	if _defs.is_empty():
		var f := FileAccess.open(PATH, FileAccess.READ)
		var data = JSON.parse_string(f.get_as_text()) if f else null
		if data is Array:
			for q in data:
				if q is Dictionary and q.get("id") is String:
					_defs[q.id] = q
					_order.append(q.id)
	return _defs

static func get_def(id: String) -> Dictionary:
	return defs().get(id, {})

## {state, step, progress} for one quest; state "" = not started.
static func status(id: String) -> Dictionary:
	var st := Game.state()
	var out := {"state": "", "step": 0, "progress": 0}
	if st == null:
		return out
	var raw: Variant = null
	if st.has_method("quest_status"):
		raw = st.call("quest_status", id)
		_read_raw(raw, out)
		return out
	var q: Variant = st.get("quests") if "quests" in st else null
	if q is Dictionary:
		_read_raw(q.get(id), out)
		return out
	if q is Object and "active" in q and "done" in q:
		var active: Dictionary = q.get("active")
		var done: Array = q.get("done")
		if active.has(id):
			out.state = "active"
			var a: Variant = active[id]
			if a is Dictionary:
				out.step = int(a.get("step", 0))
				out.progress = int(a.get("progress", 0))
		elif id in done:
			out.state = "done"
			out.step = defs().get(id, {}).get("steps", []).size()
		elif "failed" in q and q.get("failed") is Array and id in q.get("failed"):
			out.state = "failed"
		return out
	if st.has_method("active_quests"):
		if id in st.call("active_quests"):
			out.state = "active"
		elif st.has_method("done_quests") and id in st.call("done_quests"):
			out.state = "done"
		if st.has_method("quest_step"):
			out.step = int(st.call("quest_step", id))
		if st.has_method("quest_progress"):
			out.progress = int(st.call("quest_progress", id))
		return out
	_read_raw(raw, out)
	return out

static func _read_raw(raw: Variant, out: Dictionary) -> void:
	if raw is Dictionary:
		out.state = str(raw.get("state", raw.get("status", "")))
		out.step = int(raw.get("step", 0))
		out.progress = int(raw.get("progress", 0))
	elif raw is String:
		out.state = raw

## Quest ids by state, in the data file's order.
static func by_state(state: String) -> Array[String]:
	defs()
	var out: Array[String] = []
	for id in _order:
		if status(id).state == state:
			out.append(id)
	return out

## The quest the tracker shows: the tracked one while it is active, else the latest active.
static func current() -> String:
	if tracked != "" and status(tracked).state == "active":
		return tracked
	if _latest != "" and status(_latest).state == "active":
		return _latest
	var active := by_state("active")
	return active[0] if not active.is_empty() else ""

## Connects `handler(kind: String, id: String)` to every quest signal the backend has.
## kind = "new", "updated", "done", "failed" (the keys of ui_text.json quest_ui).
static func listen(owner: Object, handler: Callable) -> void:
	var st := Game.state()
	if st == null:
		return
	for i in EVENTS.size():
		var sig: String = EVENTS[i]
		if not st.has_signal(sig):
			continue
		var argc := 0
		for s in st.get_signal_list():
			if s.name == sig:
				argc = s.args.size()
		var kind: String = ["new", "updated", "done", "failed"][i]
		# drop every argument but the first (the id), then add the kind
		var cb := func(id: Variant = "") -> void:
			if kind in ["new", "updated"]:
				_latest = str(id)
			handler.call(kind, str(id))
		var c: Callable = cb if argc <= 1 else cb.unbind(argc - 1)
		if argc == 0:
			c = cb.bind("")
		st.connect(sig, c)
		# drop the connection with the screen that asked for it
		if owner is Node:
			var ref: WeakRef = weakref(st)
			(owner as Node).tree_exiting.connect(func():
				var s: Object = ref.get_ref()
				if s and s.is_connected(sig, c):
					s.disconnect(sig, c), CONNECT_ONE_SHOT)

## The step text without its trailing "(6)", and "2/6" when the step counts.
static func step_line(id: String) -> String:
	var q := get_def(id)
	var s := status(id)
	var steps: Array = q.get("steps", [])
	if steps.is_empty():
		return ""
	var i := clampi(s.step, 0, steps.size() - 1)
	var step: Dictionary = steps[i]
	var count := int(step.get("count", 1))
	var text := str(step.get("text", ""))
	if count > 1:
		var re := RegEx.create_from_string("\\s*\\(\\d+\\)\\s*$")
		text = re.sub(text, "") + "   %d/%d" % [mini(s.progress, count), count]
	return text

## The "who gave it" line in the journal: the resonance bowl, a note, or a person out in the world.
static func giver_line(id: String) -> String:
	var q := get_def(id)
	var g := str(q.get("giver", ""))
	if g == "npc":
		var who := str(q.get("giver_name", "")).strip_edges()
		return ("FROM " + who if who != "" else "FROM A KEEPER").to_upper()
	return {"radio": "OVER THE RESONANCE BOWL", "note": "FROM A NOTE"}.get(g, g.to_upper())

static func reward_line(id: String) -> String:
	var r: Dictionary = get_def(id).get("reward", {})
	var parts := []
	if int(r.get("caps", 0)) > 0:
		parts.append("%d spirit shards" % int(r.caps))
	for it in r.get("items", []):
		var item := Game.items().get_item(str(it.get("id", "")))
		var n := int(it.get("count", 1))
		var name: String = item.get("name", str(it.get("id", "")))
		parts.append(name if n <= 1 else "%d× %s" % [n, name])
	return ", ".join(parts)
