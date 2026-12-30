extends SceneTree
## Story NPC dialogue content tests (JSON + Dialogue.validate only):
##   godot --headless --path . --script res://tests/test_story_talk.gd

var failures := 0

const NPCS := ["elder_mu", "rival_shu", "herbalist_lin", "trader_an"]
const MAIN_ORDER := [
	"q_main_cold_wick",
	"q_main_oil_round",
	"q_main_quiet_tide",
	"q_main_crane_wager",
	"q_main_weirs",
	"q_main_unstruck_bell",
]
const HATS := ["none", "hood", "cap", "helmet"]
const PROPS := ["none", "lantern", "crossbow", "staff", "satchel"]

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _initialize() -> void:
	_run()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _load_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		check(false, "%s exists" % path)
		return null
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed == null:
		check(false, "%s parses as JSON" % path)
	return parsed

func _collect_effects(d: Dictionary) -> Array:
	var out: Array = []
	var nodes: Variant = d.get("nodes", {})
	if not nodes is Dictionary:
		return out
	for nid in nodes:
		var node: Variant = nodes[nid]
		if not node is Dictionary:
			continue
		for eff in node.get("do", []):
			if eff is Dictionary:
				out.append({"node": str(nid), "choice": -1, "effect": eff})
		var cs: Variant = node.get("choices", [])
		if cs is Array:
			for ci in cs.size():
				var ch: Variant = cs[ci]
				if ch is Dictionary:
					for eff in ch.get("do", []):
						if eff is Dictionary:
							out.append({"node": str(nid), "choice": ci, "effect": eff})
	return out

func _reachable_nodes(d: Dictionary) -> Dictionary:
	var nodes: Variant = d.get("nodes", {})
	var seen := {}
	if not nodes is Dictionary:
		return seen
	var queue: Array = []
	var entries: Variant = d.get("start", [])
	if entries is Array:
		for entry in entries:
			if entry is Dictionary and nodes.has(entry.get("node")):
				var id := str(entry.get("node"))
				if not seen.has(id):
					seen[id] = true
					queue.append(id)
	while not queue.is_empty():
		var cur := str(queue.pop_front())
		var node: Variant = nodes.get(cur, {})
		if not node is Dictionary:
			continue
		var cs: Variant = node.get("choices", [])
		if cs is Array:
			for ch in cs:
				if ch is Dictionary and ch.get("next") is String:
					var nx := str(ch.next)
					if nodes.has(nx) and not seen.has(nx):
						seen[nx] = true
						queue.append(nx)
	return seen

func _check_cond(cond: Variant, where: String, quest_ids: Dictionary) -> void:
	if not cond is Dictionary:
		return
	for key in ["quest_active", "quest_done", "quest_not_started"]:
		if cond.has(key) and not quest_ids.has(str(cond[key])):
			check(false, "%s: condition %s names unknown quest '%s'" % [where, key, str(cond[key])])
	if cond.has("step"):
		var st: Variant = cond["step"]
		if st is Array and not st.is_empty() and not quest_ids.has(str(st[0])):
			check(false, "%s: step condition names unknown quest '%s'" % [where, str(st[0])])

func _run() -> void:
	var lore: Variant = _load_json("res://data/lore.json")
	var quests: Variant = _load_json("res://data/quests.json")
	var landmarks: Variant = _load_json("res://data/landmarks.json")
	if not (lore is Dictionary and quests is Array and landmarks is Dictionary):
		check(false, "lore, quests and landmarks parse with expected top-level types")
		return

	var lore_names := {}
	var chars: Variant = lore.get("characters")
	if chars is Array:
		for c in chars:
			if c is Dictionary and c.get("id") is String:
				lore_names[c.id] = str(c.get("name", ""))

	var site_names := {}
	var sites: Variant = landmarks.get("sites")
	if sites is Array:
		for s in sites:
			if s is Dictionary and s.get("name") is String:
				site_names[s.name] = true

	var quest_by_id := {}
	var npc_quest_ids: Array = []
	if quests is Array:
		for q in quests:
			if q is Dictionary and q.get("id") is String:
				quest_by_id[q.id] = q
				if q.get("giver") == "npc":
					npc_quest_ids.append(q.id)

	var dialogues := {}
	for npc_id in NPCS:
		var path := "res://data/dialogue_%s.json" % npc_id
		var d: Variant = _load_json(path)
		var ok: bool = d is Dictionary
		check(ok, "dialogue_%s.json exists and parses" % npc_id)
		if not ok:
			continue
		dialogues[npc_id] = d
		var errors := Dialogue.validate(d)
		check(errors.is_empty(), "dialogue_%s.json passes Dialogue.validate (%s)" % [npc_id, "; ".join(errors)])
		check(d.get("npc") == npc_id, "%s: npc id matches the file name" % npc_id)
		check(d.get("name") == lore_names.get(npc_id, ""), "%s: name '%s' matches lore" % [npc_id, str(d.get("name", ""))])
		check(d.get("title") is String and not str(d.title).strip_edges().is_empty(), "%s: has a title (%s)" % [npc_id, str(d.get("title", ""))])
		check(d.get("site") is String and site_names.has(d.site), "%s: site '%s' is a landmarks site" % [npc_id, str(d.get("site", ""))])
		var look: Variant = d.get("look")
		var look_ok: bool = look is Dictionary and look.get("tint") is Array and (look.tint as Array).size() >= 3 and str(look.get("hat", "")) in HATS and str(look.get("prop", "")) in PROPS
		check(look_ok, "%s: look has tint, a known hat and a known prop" % npc_id)

		# every node is reachable from some start entry (ignoring conditions)
		var nodes: Variant = d.get("nodes", {})
		var seen := _reachable_nodes(d)
		var unreachable: Array = []
		if nodes is Dictionary:
			for nid in nodes:
				if not seen.has(str(nid)):
					unreachable.append(str(nid))
		check(unreachable.is_empty(), "%s: every node is reachable (unreachable: %s)" % [npc_id, str(unreachable)])

		# conditions name real quests
		var bad_cond := [0]
		var entries: Variant = d.get("start", [])
		if entries is Array:
			for ei in entries.size():
				if entries[ei] is Dictionary and entries[ei].has("if"):
					_check_cond(entries[ei].if, "%s.start[%d]" % [npc_id, ei], quest_by_id)
		if nodes is Dictionary:
			for nid in nodes:
				var node: Variant = nodes[nid]
				if not node is Dictionary:
					continue
				var cs: Variant = node.get("choices", [])
				if cs is Array:
					for ci in cs.size():
						if cs[ci] is Dictionary and cs[ci].has("if"):
							_check_cond(cs[ci].if, "%s.%s.choice[%d]" % [npc_id, str(nid), ci], quest_by_id)
		check(bad_cond[0] == 0, "%s: every condition names an existing quest" % npc_id)

	# --- quests startable by exactly one NPC ---
	var starters := {}
	for npc_id in NPCS:
		if not dialogues.has(npc_id):
			continue
		var seen_q := {}
		for e in _collect_effects(dialogues[npc_id]):
			var eff: Dictionary = e.effect
			if not eff.has("start_quest"):
				continue
			var qid := str(eff.start_quest)
			if seen_q.has(qid):
				continue
			seen_q[qid] = true
			if not starters.has(qid):
				starters[qid] = []
			starters[qid].append(npc_id)
	for qid in npc_quest_ids:
		var who: Array = starters.get(qid, [])
		check(who.size() == 1, "quest %s is startable by exactly one NPC (%s)" % [qid, str(who)])
	for qid in starters.keys():
		var def: Variant = quest_by_id.get(qid)
		check(def is Dictionary and def.get("giver") == "npc", "start_quest %s names an npc quest" % str(qid))

	# --- main chain offered in order, gated on the previous quest being done ---
	var main_starters := {}
	for qid in MAIN_ORDER:
		var found: Array = []
		for npc_id in NPCS:
			if not dialogues.has(npc_id):
				continue
			for e in _collect_effects(dialogues[npc_id]):
				if e.effect.has("start_quest") and str(e.effect.start_quest) == qid:
					found.append({"npc": npc_id, "node": e.node, "choice": int(e.choice)})
		main_starters[qid] = found
		check(found.size() == 1, "main quest %s has one start_quest effect (%d)" % [qid, found.size()])
		if found.size() != 1:
			continue
		var at: Dictionary = found[0]
		var npc_id: String = at.npc
		var offer_node: String = at.node
		check(int(at.choice) == -1, "main quest %s is started by its offer node's do, not a choice" % qid)
		# the offer node must not be reachable through any choice (only its start entry gates it)
		var linked := false
		var d: Dictionary = dialogues[npc_id]
		var nodes: Dictionary = d.nodes
		for nid in nodes:
			var node: Dictionary = nodes[nid]
			for ch in node.get("choices", []):
				if ch is Dictionary and ch.get("next") == offer_node:
					linked = true
		check(not linked, "main quest %s offer node is gated only by its start entry" % qid)
		var entries: Array = d.start
		var offers: Array = []
		for entry in entries:
			if entry is Dictionary and str(entry.get("node", "")) == offer_node:
				offers.append(entry)
		check(not offers.is_empty(), "main quest %s offer node has a start entry" % qid)
		var idx := MAIN_ORDER.find(qid)
		for entry in offers:
			var cond: Variant = entry.get("if", {})
			var cond_ok: bool = cond is Dictionary and str(cond.get("quest_not_started", "")) == qid
			if idx > 0:
				cond_ok = cond_ok and cond is Dictionary and str(cond.get("quest_done", "")) == MAIN_ORDER[idx - 1]
			check(cond_ok, "main quest %s is offered only when %s %s" % [qid, qid, "is not started" if idx == 0 else "follows " + MAIN_ORDER[idx - 1]])

	# --- every talk_* read target in quests.json is set by some node/choice ---
	var talk_targets := {}
	for q in quests:
		if not q is Dictionary or not q.get("steps") is Array:
			continue
		for st in q.steps:
			if st is Dictionary and st.get("type") == "read" and st.get("target") is String and str(st.target).begins_with("talk_"):
				talk_targets[st.target] = true
	check(not talk_targets.is_empty(), "quests.json has talk_* read targets (%d)" % talk_targets.size())
	var flags_set := {}
	for npc_id in NPCS:
		if not dialogues.has(npc_id):
			continue
		for e in _collect_effects(dialogues[npc_id]):
			if e.effect.has("flag"):
				flags_set[str(e.effect.flag)] = true
	for t in talk_targets:
		check(flags_set.has(t), "talk flag %s is set by some dialogue effect" % t)

	# --- elder_mu spawns the boss at the kill step's site, before the fight ---
	var kill_sites := {}
	var bell_q: Variant = quest_by_id.get("q_main_unstruck_bell")
	if bell_q is Dictionary and bell_q.get("steps") is Array:
		for st in bell_q.steps:
			if st is Dictionary and st.get("type") == "visit" and st.get("target") is String:
				kill_sites[st.target] = true
	if dialogues.has("elder_mu"):
		var mu: Dictionary = dialogues["elder_mu"]
		var spawns: Array = []
		for e in _collect_effects(mu):
			if e.effect.has("spawn_boss"):
				spawns.append(e)
		check(spawns.size() >= 1, "elder_mu uses spawn_boss before the bell_warden fight (%d)" % spawns.size())
		for sp in spawns:
			var val: Variant = sp.effect.spawn_boss
			var val_ok: bool = val is Array and (val as Array).size() == 2 and str(val[0]) == "bell_warden" and site_names.has(str(val[1]))
			check(val_ok, "elder_mu spawn_boss names bell_warden at a landmarks site (%s)" % str(val))
			check(val_ok and kill_sites.has(str(val[1])), "elder_mu spawn_boss uses a site of the boss quest (%s)" % (str(val[1]) if val is Array and (val as Array).size() >= 2 else ""))
			var gated := false
			for entry in mu.start:
				if entry is Dictionary and str(entry.get("node", "")) == str(sp.node):
					var cond: Variant = entry.get("if", {})
					if cond is Dictionary and str(cond.get("quest_active", "")) == "q_main_unstruck_bell" and not cond.has("quest_done"):
						gated = true
			check(gated, "spawn_boss node is entered while q_main_unstruck_bell is active, before the fight")
		var ending_ok := false
		for entry in mu.start:
			if entry is Dictionary:
				var cond: Variant = entry.get("if", {})
				if cond is Dictionary and cond.get("quest_done") == "q_main_unstruck_bell" and mu.nodes.has(entry.get("node")):
					ending_ok = true
		check(ending_ok, "elder_mu has an ending start entry gated on quest_done q_main_unstruck_bell")
