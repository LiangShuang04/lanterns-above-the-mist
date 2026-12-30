extends SceneTree
## Encounters tests: godot --headless --path . --script res://tests/test_gameplay_encounters.gd
## Data validation, spawn placement, camp/cache, ambush, patrol, dread, relay interaction,
## save sidecar round trip, LootTiers rarity weights.

var failures := 0
var gs: Node
var test_dir := "user://test_enc_%d" % OS.get_process_id()

func _initialize() -> void:
	call_deferred("_run")
	create_timer(150.0).timeout.connect(func():
		push_error("Encounter tests timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await physics_frame
	await process_frame

func _wipe(dir: String) -> void:
	var d := DirAccess.open(dir)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)
	DirAccess.remove_absolute(dir)

func _ring_danger(rings: Array, p: Vector2) -> int:
	var d := p.length()
	for ring: Dictionary in rings:
		if d <= float(ring.max_dist):
			return int(ring.danger)
	return int((rings.back() as Dictionary).danger)

func _ring_index(rings: Array, p: Vector2) -> int:
	var d := p.length()
	for i in rings.size():
		if d <= float((rings[i] as Dictionary).max_dist):
			return i
	return rings.size() - 1

func _enemy_by_uid(main: Node) -> Dictionary:
	var out := {}
	for n in get_nodes_in_group("enemy"):
		var uid := str(n.get("spawn_uid")) if n.get("spawn_uid") != null else ""
		if uid != "":
			out[uid] = n
	return out

func _uid_list(enc: Dictionary) -> Array:
	var ids: Array = []
	var index := 0
	for member: Dictionary in enc.get("members", []):
		for k in int(member.count):
			ids.append("%s#%d" % [str(enc.id), index])
			index += 1
	return ids

func _key_interact() -> void:
	var press := InputEventAction.new()
	press.action = "interact"
	press.pressed = true
	Input.parse_input_event(press)
	Input.flush_buffered_events()
	await frames(2)
	var release := InputEventAction.new()
	release.action = "interact"
	release.pressed = false
	Input.parse_input_event(release)
	Input.flush_buffered_events()
	await frames(2)

func _ground_at(terrain: Terrain3D, p: Vector3) -> float:
	return terrain.data.get_height(p)

func _run() -> void:
	gs = root.get_node("GameState")
	_wipe(test_dir)
	gs.save_dir = test_dir
	gs.set_physics_process(false)
	var inv := root.get_node("Inventory")
	var vitals := root.get_node("Vitals")
	inv.clear()
	vitals.reset()

	# --- data validation (static) ---
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/encounters.json"))
	var enemy_defs: Array = JSON.parse_string(FileAccess.get_file_as_string("res://data/enemies.json"))
	var enemy_ids := {}
	for e: Dictionary in enemy_defs:
		enemy_ids[e.id] = true
	var rings: Array = data.get("rings", [])
	var encs: Array = data.get("encounters", [])
	var ids := {}
	var kinds := {}
	var total_members := 0
	var known_kinds := ["camp", "ambush", "patrol", "dread", "relay"]
	var bad_enemy := []
	var bad_anchor := []
	var bad_tier := []
	var seen_ring := {}
	for enc: Dictionary in encs:
		var id := str(enc.get("id", ""))
		if ids.has(id):
			bad_anchor.append("dup:" + id)
		ids[id] = true
		var kind := str(enc.get("kind", ""))
		kinds[kind] = int(kinds.get(kind, 0)) + 1
		for member: Dictionary in enc.get("members", []):
			var eid := str(member.get("enemy", ""))
			if not enemy_ids.has(eid):
				bad_enemy.append(eid)
			total_members += int(member.get("count", 0))
		if enc.has("anchor") and not str(enc.anchor).begins_with("Ruin"):
			bad_anchor.append(str(enc.anchor))
		if enc.has("cache"):
			var tier := int(enc.cache.get("tier", 0))
			if tier < 1 or tier > 3:
				bad_tier.append("%s:%d" % [id, tier])
		if enc.has("at") and kind == "relay":
			seen_ring[id] = true
	check(data.get("version") == 1 and not bool(data.get("replace_random_spawns", true)), "encounters.json: version 1, replace_random_spawns false")
	check(ids.size() == encs.size() and kinds.get("camp", 0) == 4 and kinds.get("ambush", 0) == 3 and kinds.get("patrol", 0) == 2 and kinds.get("dread", 0) == 1 and kinds.get("relay", 0) == 4 and encs.all(func(e): return str(e.kind) in known_kinds), "encounters.json: %d encounters, ids unique, kinds 4 camps / 3 ambushes / 2 patrols / 1 dread / 4 relays" % encs.size())
	check(bad_enemy.is_empty() and bad_tier.is_empty() and bad_anchor.is_empty() and total_members <= 22, "encounters.json: enemy ids exist, anchors Ruin*, cache tiers 1-3, %d total members (<= 22)" % total_members)
	# the story team owns the display names: read them from encounters.json and only
	# require that every named encounter (camp, dread, relay) carries one and they are unique
	var names_ok := true
	var seen_names := {}
	for enc: Dictionary in encs:
		if str(enc.get("kind", "")) in ["camp", "dread", "relay"]:
			var nm := str(enc.get("name", ""))
			if nm == "" or seen_names.has(nm):
				names_ok = false
			seen_names[nm] = true
	check(names_ok and seen_names.size() == 9, "Every camp/dread/relay carries a unique display name from encounters.json (%d named)" % seen_names.size())

	# --- spawn (world.gd -> Gameplay.install already adds World/Encounters) ---
	var killed_uid := "patrol_outer_loop#0"
	gs.killed.append(killed_uid)
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	var player := main.get_node("Player") as CharacterBody3D
	var terrain := main.get_node("Terrain") as Terrain3D
	var enemies_root := main.get_node("Enemies") as Node3D
	var start := Vector2.ZERO
	var anchors_ok := true
	for enc: Dictionary in encs:
		if enc.has("anchor") and main.get_node_or_null("Ruins/" + str(enc.anchor)) == null:
			anchors_ok = false
	check(anchors_ok, "encounters.json: every anchor names an existing World/Ruins node")

	var prog: Node = root.get_node_or_null("Progression")
	check(prog != null and prog.has_method("add_xp") and Gameplay.progression() == prog, "Real /root/Progression autoload is present")
	prog.reset()
	var gains: Array = []
	var on_gain := func(amount: int, source: String, at: Vector3): gains.append([amount, source, at])
	prog.xp_gained.connect(on_gain)

	var hooked_enc := main.get_node_or_null("Encounters")
	var enc_node := Encounters.spawn(main)
	var enc_again := Encounters.spawn(main)
	check(enc_node != null and hooked_enc is Encounters and enc_node == hooked_enc and enc_again == enc_node and enc_node.name == "Encounters" and enc_node.get_parent() == main, "Gameplay.install created World/Encounters; Encounters.spawn is idempotent")
	var enc := enc_node as Encounters
	await frames(2)

	# danger vs ring, relay distribution (resolved positions)
	var danger_ok := true
	var ring_detail := ""
	for entry: Dictionary in encs:
		var kind := str(entry.kind)
		var danger := int(entry.get("danger", 0))
		if kind in ["camp", "dread", "ambush"]:
			var rec: Dictionary = enc.records[str(entry.id)]
			var c: Vector3 = rec.center
			if _ring_danger(rings, Vector2(c.x, c.z)) < danger:
				danger_ok = false
				ring_detail = str(entry.id)
		elif kind == "patrol":
			for wp: Vector3 in enc.records[str(entry.id)].route:
				if _ring_danger(rings, Vector2(wp.x, wp.z)) < danger:
					danger_ok = false
					ring_detail = str(entry.id)
	check(danger_ok, "Every encounter's danger matches its ring (danger <= ring danger) %s" % ring_detail)
	var relay_near := 0
	var relay_rings := {}
	var relay_detail := ""
	var relay_names_ok := true
	for id in enc.relays:
		var relay: RelayMast = enc.relays[id]
		var rp := Vector2(relay.global_position.x, relay.global_position.z)
		var dist := rp.length()
		if dist <= 12.0:
			relay_near += 1
		relay_rings[_ring_index(rings, rp)] = true
		relay_detail += "%s@%.1f(ring%d) " % [id, dist, _ring_index(rings, rp)]
		if not relay.display_name.ends_with(" Spirit Beacon"):
			relay_names_ok = false
	check(relay_near == 1 and relay_rings.has(1) and relay_rings.has(2) and relay_rings.has(3), "Relays: one within 12 m of start, one per ring 1-3: %s" % relay_detail)
	check(relay_names_ok, "Respawn point display names end with 'Spirit Beacon'")

	# every expected member exists with the right uid, under World/Enemies, on the ground, outside ruins
	var by_uid := _enemy_by_uid(main)
	var expected := {}
	for entry: Dictionary in encs:
		for uid: String in _uid_list(entry):
			if uid != killed_uid:
				expected[uid] = str(entry.id)
	var missing := []
	var parent_ok := true
	var ground_ok := true
	var ruin_ok := true
	var hidden_ok := true
	for uid in expected:
		if not by_uid.has(uid):
			missing.append(uid)
			continue
		var e: Node3D = by_uid[uid]
		if e.get_parent() != enemies_root:
			parent_ok = false
		var pos := e.global_position
		var h := terrain.data.get_height(pos)
		var in_ruin := false
		for r in main.ruin_rects:
			if r.has_point(Vector2(pos.x, pos.z)):
				in_ruin = true
		if in_ruin:
			ruin_ok = false
		if uid.begins_with("trap_"):
			hidden_ok = hidden_ok and absf(pos.y - (h + 0.05 - 1.5)) < 0.15 and not e.visible and e.process_mode == Node.PROCESS_MODE_DISABLED
		elif absf(pos.y - h) > 0.3:
			ground_ok = false
	check(missing.is_empty() and by_uid.has(killed_uid) == false, "Every member spawns under Encounters with its uid (%d spawned), killed uid '%s' not respawned" % [expected.size(), killed_uid])
	check(parent_ok and ground_ok and ruin_ok, "Members live under World/Enemies, on the ground, outside ruin rects (parent %s, ground %s, ruin %s)" % [parent_ok, ground_ok, ruin_ok])
	check(hidden_ok, "Ambush members start hidden underground, invisible and disabled")
	# safe start: the dedicated first patrol (safe_dist < 40) stands a little beyond the
	# terrace with two weak tier-1 members; every other member, cache and waypoint is
	# >= 40 m from the start, and nothing here has engaged before the player moves
	var closest_member := 999.0
	var closest_uid := ""
	var members_far := true
	var early_members := 0
	var early_members_ok := true
	var engaged := []
	var enc_by_id := {}
	for entry: Dictionary in encs:
		enc_by_id[str(entry.id)] = entry
	for uid in expected:
		var e: Node3D = by_uid[uid]
		var d := Vector2(e.global_position.x, e.global_position.z).length()
		if d < closest_member:
			closest_member = d
			closest_uid = uid
		var enc_id := ""
		for key in enc_by_id:
			if uid.begins_with(str(key) + "#"):
				enc_id = str(key)
				break
		var need := 40.0
		if enc_by_id.has(enc_id):
			need = float((enc_by_id[enc_id] as Dictionary).get("safe_dist", 40.0))
		if need < 40.0:
			early_members += 1
			var ed: Variant = e.get("data")
			var tier := int((ed as Dictionary).get("tier", 9)) if ed is Dictionary else 9
			early_members_ok = early_members_ok and d >= need and d < 40.0 and tier == 1
		elif d < 40.0:
			members_far = false
		var st := str(e.get("state"))
		if st in ["alert", "chase", "attack", "windup", "recover"]:
			engaged.append("%s:%s" % [uid, st])
	var waypoints_far := true
	var closest_wp := 999.0
	for entry: Dictionary in encs:
		if str(entry.kind) == "patrol":
			var need := float(entry.get("safe_dist", 40.0))
			for wp: Vector3 in enc.records[str(entry.id)].route:
				var wd := Vector2(wp.x, wp.z).length()
				closest_wp = minf(closest_wp, wd)
				if wd < need or (need >= 40.0 and wd < 40.0):
					waypoints_far = false
	var caches_far := true
	for id in enc.caches:
		var c: Node3D = enc.caches[id]
		if Vector2(c.global_position.x, c.global_position.z).length() < 40.0:
			caches_far = false
	check(early_members == 2 and early_members_ok, "First pack: two tier-1 members of the early patrol stand within the safe start band (%d members, ok %s)" % [early_members, str(early_members_ok)])
	check(members_far and waypoints_far and caches_far, "Safe start: every other encounter member (closest overall %s@%.1f), cache and patrol waypoint (closest %.1f) is >= 40 m from start" % [closest_uid, closest_member, closest_wp])
	check(engaged.is_empty(), "Safe start: no encounter enemy has engaged before the player moves %s" % str(engaged))
	var dread_enemy: Node = by_uid.get("dread_penitents_dock#0")
	check(dread_enemy != null and not (dread_enemy.elite as Dictionary).is_empty() and dread_enemy.enemy_id == "bloated_penitent", "Dread site spawns a forced-elite bloated_penitent")

	# freeze non-ambush enemies so survival/relay checks are not disturbed
	for n in get_nodes_in_group("enemy"):
		if not str(n.get("spawn_uid")).begins_with("trap_"):
			n.set_physics_process(false)

	# --- camp: kill all members, cache unlocks, open spills loot with a consumable ---
	var camp_id := "camp_ticket_yard"
	var camp_rec: Dictionary = enc.records[camp_id]
	var cache: SalvageCache = enc.caches[camp_id]
	check(not cache.unlocked and not cache.is_open and cache.lamp_mat.emission.is_equal_approx(SalvageCache.LOCKED_COLOR), "Sealed chest starts bound with a crimson seal")
	var camp_uids := _uid_list(encs.filter(func(e): return e.id == camp_id)[0])
	for uid in camp_uids:
		by_uid[uid].take_hit(999999.0, by_uid[uid].global_position)
	await frames(2)
	var xp_camp: bool = gains.any(func(g): return str(g[1]) == "camp" and int(g[0]) == int(camp_rec.xp_bonus))
	check(cache.unlocked and not cache.is_open and cache.lamp_mat.emission.is_equal_approx(SalvageCache.OPEN_COLOR) and xp_camp, "Defeating every guardian unseals the chest (jade seal) and awards %d waystation xp through real Progression" % int(camp_rec.xp_bonus))
	var before_open := get_nodes_in_group("pickup").size()
	var opened_ok: bool = cache.open(main, terrain)
	await frames(2)
	var fresh: Array = get_nodes_in_group("pickup").filter(func(p): return not p.has_meta("loot_uid") and p.global_position.distance_to(cache.global_position) < 2.5)
	var any_consumable: bool = fresh.any(func(p): return str(Game.items().get_item(p.item_id).category) == "consumable")
	check(opened_ok and cache.is_open and fresh.size() >= 1 and any_consumable and get_nodes_in_group("pickup").size() > before_open, "Opening the cache spills %d pickups near it, including a consumable" % fresh.size())
	var again: bool = cache.open(main, terrain)
	check(not again and camp_id in enc.opened_caches, "Opened cache opens only once and is remembered in opened_caches")

	# --- ambush: hidden until the player enters the radius, then rises and chases ---
	var trap_id := "trap_drift_a"
	var trap_rec: Dictionary = enc.records[trap_id]
	var trap_enemies: Array = trap_rec.enemies
	var particles := trap_rec.particles as GPUParticles3D
	check(particles != null and particles.one_shot and not bool(trap_rec.triggered), "Ambush has a tell GPUParticles3D and is not triggered while the player is far")
	var trap_center: Vector3 = trap_rec.center
	var trap_radius := float(trap_rec.radius)
	var spot := trap_center + Vector3(trap_radius - 1.0, 0, 0)
	spot.y = terrain.data.get_height(spot) + 0.05
	player.global_position = spot
	player.velocity = Vector3.ZERO
	var triggered := false
	for i in 40:
		await physics_frame
		if bool(trap_rec.triggered):
			triggered = true
			break
	var hidden_during_rise: bool = triggered and bool(trap_rec.rising) and trap_enemies.all(func(e): return e.process_mode == Node.PROCESS_MODE_DISABLED and e.visible)
	check(hidden_during_rise, "Ambush triggers when the player enters trigger_radius and starts rising (visible, still disabled)")
	var rose := false
	for i in 80:
		await physics_frame
		if trap_enemies.all(func(e): return is_instance_valid(e) and e.process_mode != Node.PROCESS_MODE_DISABLED):
			rose = true
			break
	var on_ground := rose and trap_enemies.all(func(e): return absf(e.global_position.y - terrain.data.get_height(e.global_position)) < 0.3)
	var alert_state := rose and trap_enemies.all(func(e): return str(e.state) in ["alert", "chase", "windup"])
	check(rose and on_ground and alert_state, "Ambush members rise to the surface, re-enable and alert after trigger")
	var chasing := false
	for i in 90:
		await physics_frame
		if trap_enemies.all(func(e): return str(e.state) == "chase"):
			chasing = true
			break
	check(chasing, "Ambush members chase the player after the alert telegraph")
	for e in trap_enemies:
		if is_instance_valid(e):
			e.set_physics_process(false)
	player.global_position = Vector3(0, terrain.data.get_height(Vector3.ZERO) + 0.05, 0)
	player.velocity = Vector3.ZERO
	vitals.reset()
	await frames(2)

	# --- regression: freeing an ambush member mid-rise must not crash or stop the rest ---
	var trap_b_id := "trap_drift_b"
	var trap_b_rec: Dictionary = enc.records[trap_b_id]
	var trap_b_enemies: Array = trap_b_rec.enemies
	var b_center: Vector3 = trap_b_rec.center
	var b_spot := b_center + Vector3(float(trap_b_rec.radius) - 1.0, 0, 0)
	b_spot.y = terrain.data.get_height(b_spot) + 0.05
	player.global_position = b_spot
	player.velocity = Vector3.ZERO
	var b_triggered := false
	for i in 40:
		await physics_frame
		if bool(trap_b_rec.triggered):
			b_triggered = true
			break
	var b_freed_mid_rise := false
	if b_triggered and bool(trap_b_rec.rising) and trap_b_enemies.size() >= 2:
		var victim: Variant = trap_b_enemies[0]
		if is_instance_valid(victim):
			var vn := victim as Node
			if vn:
				vn.queue_free()
				b_freed_mid_rise = true
	for i in 80:
		await physics_frame
		if not bool(trap_b_rec.rising):
			break
	var b_survivors_ok := b_triggered
	for i in trap_b_enemies.size():
		if i == 0 and b_freed_mid_rise:
			continue
		var raw: Variant = trap_b_enemies[i]
		if not is_instance_valid(raw):
			b_survivors_ok = false
			continue
		var e := raw as Node3D
		if e == null or e.process_mode == Node.PROCESS_MODE_DISABLED:
			b_survivors_ok = false
	check(b_freed_mid_rise and b_survivors_ok and not bool(trap_b_rec.rising), "Freeing an ambush member mid-rise: no crash, remaining members finish rising and re-enable")
	for e in trap_b_enemies:
		if is_instance_valid(e):
			var en := e as Node
			if en and en.has_method("set_physics_process"):
				en.set_physics_process(false)
	player.global_position = Vector3(0, terrain.data.get_height(Vector3.ZERO) + 0.05, 0)
	player.velocity = Vector3.ZERO
	vitals.reset()
	prog.reset()
	await frames(2)

	# --- patrol: home advances to the next waypoint ---
	var patrol_id := "patrol_switchyard"
	var patrol_rec: Dictionary = enc.records[patrol_id]
	var patrol_enemies: Array = patrol_rec.enemies
	var route: Array = patrol_rec.route
	var wp0: Vector3 = route[0]
	var wp1: Vector3 = route[1]
	var home_before: bool = patrol_enemies.all(func(e): return Vector2(e.home.x - wp0.x, e.home.z - wp0.z).length() < 0.2)
	for i in patrol_enemies.size():
		var e: Node3D = patrol_enemies[i]
		e.set_physics_process(false)
		e.global_position = wp0 + Vector3(0.2 * i, 0, 0)
	var advanced := false
	for i in 320:
		await physics_frame
		if int(patrol_rec.index) == 1 and patrol_enemies.all(func(e): return Vector2(e.home.x - wp1.x, e.home.z - wp1.z).length() < 0.2):
			advanced = true
			break
	check(home_before and advanced, "Patrol: homes start at waypoint 0 and advance to waypoint 1 once the pack is within 3 m")

	# --- relay: rewiring by interaction sets respawn, health, Signal and current ---
	var relay_a: RelayMast = enc.relays["relay_platform"]
	var relay_b: RelayMast = enc.relays["relay_north"]
	check(not relay_a.lit and not relay_a.current and relay_a.light.light_energy == 0.0, "Relay starts dark")
	var at_a := relay_a.global_position + Vector3(1.4, 0, 0)
	at_a.y = terrain.data.get_height(at_a) + 0.05
	player.global_position = at_a
	player.velocity = Vector3.ZERO
	vitals.health = 50.0
	await frames(14)
	var prompt_ok: bool = enc._prompt != null and "Awaken spirit beacon" in enc._prompt.text and enc._nearest_interactable() == relay_a
	await _key_interact()
	var near_ok: bool = gs.start_position.distance_to(relay_a.global_position) < 0.1
	var xp_relay: bool = gains.any(func(g): return str(g[1]) == "relay" and int(g[0]) == relay_a.xp_bonus)
	check(prompt_ok and relay_a.lit and relay_a.current and enc.current_relay_id == "relay_platform", "Looking at a spirit beacon shows the prompt; E awakens it and makes it current")
	check(near_ok and vitals.health >= 64.9 and vitals.health <= 66.0 and xp_relay, "Awakening sets start_position to the beacon, +15 health (%.1f) and %d cultivation xp through real Progression" % [vitals.health, relay_a.xp_bonus])

	var at_b := relay_b.global_position + Vector3(1.4, 0, 0)
	at_b.y = terrain.data.get_height(at_b) + 0.05
	player.global_position = at_b
	player.velocity = Vector3.ZERO
	vitals.health = 70.0
	await frames(14)
	await _key_interact()
	check(relay_b.lit and relay_b.current and relay_a.lit and not relay_a.current and enc.current_relay_id == "relay_north", "Awakening a second beacon makes it current; the old one stays lit, dim")
	check(relay_b.lamp_mat.emission_energy_multiplier > relay_a.lamp_mat.emission_energy_multiplier and gs.start_position.distance_to(relay_b.global_position) < 0.1, "Current beacon pearl is brighter jade and start_position moved to it")

	# --- save sidecar round trip ---
	var ok_save: bool = gs.save_game("enc1")
	var sidecar: String = str(gs.save_path("enc1")).get_basename() + ".encounters.json"
	var side: Variant = JSON.parse_string(FileAccess.get_file_as_string(sidecar)) if FileAccess.file_exists(sidecar) else null
	var side_ok: bool = ok_save and side is Dictionary and camp_id in side.get("opened_caches", []) and "relay_platform" in side.get("relays", []) and "relay_north" in side.get("relays", []) and str(side.get("current_relay", "")) == "relay_north"
	check(side_ok, "Saving writes the sidecar next to the save: opened_caches, relays, current_relay")

	var got := [""]
	gs.loaded.connect(func(s): got[0] = s, CONNECT_ONE_SHOT)
	var ok_load: bool = gs.load_game("enc1")
	for i in 600:
		if got[0] != "":
			break
		await process_frame
	await frames(5)
	main = current_scene as Node3D
	check(ok_load and got[0] == "enc1" and main != null, "Loading rebuilds the world")
	var enc2 := Encounters.spawn(main) as Encounters
	await frames(2)
	var new_cache: SalvageCache = enc2.caches.get(camp_id)
	var new_a: RelayMast = enc2.relays.get("relay_platform")
	var new_b: RelayMast = enc2.relays.get("relay_north")
	var new_e: RelayMast = enc2.relays.get("relay_east")
	var by_uid2 := _enemy_by_uid(main)
	var camp_uids_absent: bool = camp_uids.all(func(uid): return not by_uid2.has(uid))
	var restore_ok: bool = new_cache != null and new_cache.is_open and new_cache.unlocked and new_a != null and new_a.lit and not new_a.current and new_b != null and new_b.lit and new_b.current and new_e != null and not new_e.lit and gs.start_position.distance_to(new_b.global_position) < 0.1
	check(restore_ok, "Load restores the opened cache, relay lamps (current bright) and respawn at the current relay")
	check(camp_uids_absent and not by_uid2.has(killed_uid), "Load does not respawn killed camp members or the killed patrol uid")

	# --- LootTiers ---
	var rng := RandomNumberGenerator.new()
	rng.seed = 123456
	var consumable_ok := true
	var ids_ok := true
	for tier in [1, 2, 3]:
		for i in 50:
			var drops := LootTiers.roll(tier, 3, rng)
			consumable_ok = consumable_ok and drops.any(func(d): return str(Game.items().get_item(str(d.id)).category) == "consumable")
			for d in drops:
				var it := Game.items().get_item(str(d.id))
				ids_ok = ids_ok and not it.is_empty() and str(it.category) in LootTiers.CATEGORIES and str(it.category) != "junk" and int(d.count) >= 1
	check(consumable_ok and ids_ok, "LootTiers: every cache roll includes a consumable; only weapon/armor/consumable/material/tool items")
	var rare := 0
	var total := 0
	for i in 2000:
		var drops := LootTiers.roll(3, 1, rng)
		for d in drops:
			total += 1
			if str(Game.items().get_item(str(d.id)).rarity) == "rare":
				rare += 1
	var share := float(rare) / maxf(1.0, float(total))
	check(share >= 0.30 and share <= 0.40, "LootTiers tier 3: rare share %.1f%% over 2000 rolls (30-40%%)" % (share * 100.0))
	var t1_common := 0
	var t1_total := 0
	var rng1 := RandomNumberGenerator.new()
	rng1.seed = 777
	for i in 1000:
		var drops := LootTiers.roll(1, 1, rng1)
		for d in drops:
			t1_total += 1
			if str(Game.items().get_item(str(d.id)).rarity) == "common":
				t1_common += 1
	var share1 := float(t1_common) / maxf(1.0, float(t1_total))
	check(share1 >= 0.68 and share1 <= 0.82, "LootTiers tier 1: common share %.1f%% over 1000 rolls (~75%%)" % (share1 * 100.0))

	if prog and prog.xp_gained.is_connected(on_gain):
		prog.xp_gained.disconnect(on_gain)
	if prog:
		prog.reset()
	_wipe(test_dir)
	inv.clear()
	vitals.reset()
	if main:
		main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
