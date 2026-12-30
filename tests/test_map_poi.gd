extends SceneTree
## Discoveries tests: springs, caves and sect sites on the maps:
## godot --headless --path . --script res://tests/test_map_poi.gd
## Runs against the real autoloads and the real world. Uses its own user://map_poi_test.cfg
## and deletes it afterwards. Time is stepped with a fixed delta (Discoveries.step).

const TEST_CFG := "user://map_poi_test.cfg"

class FakeSpells extends Node:
	signal qi_changed(qi: float, max_qi: float)
	var qi := 10.0
	var max_qi := 100.0

var failures := 0

func check(cond: bool, what: String) -> void:
	if cond:
		print("PASS ", what)
	else:
		failures += 1
		print("FAIL ", what)

func _initialize() -> void:
	call_deferred("_run")
	create_timer(90.0).timeout.connect(func():
		push_error("map poi test suite timed out")
		quit(1))

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _rm(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

func _json(path: String) -> Variant:
	var f := FileAccess.open(path, FileAccess.READ)
	return JSON.parse_string(f.get_as_text()) if f else null

## Steps Discoveries with a fixed delta; its own _process is off in the test.
func _advance(disc: Discoveries, seconds: float, dt := 0.05) -> void:
	var t := 0.0
	while t < seconds - 0.000001:
		var d := minf(dt, seconds - t)
		disc.step(d)
		t += d

func _place(player: CharacterBody3D, terrain: Terrain3D, x: float, z: float) -> void:
	var y := terrain.data.get_height(Vector3(x, 0.0, z))
	player.global_position = Vector3(x, y + 0.05, z)
	if "velocity" in player:
		player.set("velocity", Vector3.ZERO)

func _find_poi(disc: Discoveries, id: String) -> Discoveries.Poi:
	for p in disc.pois:
		if p.id == id:
			return p
	return null

func _run() -> void:
	root.size = Vector2i(1280, 720)
	_rm(TEST_CFG)
	Discoveries.default_cfg_path = TEST_CFG
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	await _frames(6)
	var disc := main.get_node_or_null("Discoveries") as Discoveries
	var data := main.get_node_or_null("MapData") as MapData
	var full := main.get_node_or_null("WorldMap") as WorldMap
	var mini := main.get_node_or_null("Minimap") as Minimap
	var sense := main.get_node_or_null("SpiritSense") as SpiritSense
	var player := main.get_node("Player") as CharacterBody3D
	var terrain := main.get_node("Terrain") as Terrain3D
	check(disc != null and data != null and full != null and mini != null and sense != null and terrain != null, "discoveries, map data, minimap, full map, Spirit Sense and terrain are in the world")
	if disc == null or data == null or full == null or mini == null or sense == null or terrain == null:
		quit(1)
		return
	check(data.discoveries == disc, "MapData.discoveries points at the Discoveries node")
	check(disc.cfg_path == TEST_CFG, "the test config path is used (%s)" % disc.cfg_path)
	if "invulnerable" in player:
		player.set("invulnerable", true)
	player.set_physics_process(false)
	Game.vitals().reset()
	# Deterministic clock: the test drives Discoveries.step() (and SpiritSense.cast()).
	disc.set_process(false)
	sense.set_process(false)

	# --- 1. data/map_poi.json and the places the world really builds
	var raw: Variant = _json("res://data/map_poi.json")
	check(raw is Dictionary and raw.get("places", []) is Array and raw.get("places", []).size() >= 3, "data/map_poi.json has hand-placed places")
	var places: Array = raw.get("places", []) if raw is Dictionary else []
	var ids := {}
	var names := {}
	var kinds := {}
	var bounds_ok := true
	var ruins_ok := true
	var hand_names := {}
	for p in places:
		if not (p is Dictionary):
			continue
		ids[str(p.get("id", ""))] = true
		names[str(p.get("name", ""))] = true
		kinds[str(p.get("kind", ""))] = true
		hand_names[str(p.get("name", ""))] = true
		var pos: Array = p.get("position", [])
		var q := Vector2(float(pos[0]), float(pos[1])) if pos.size() >= 2 else Vector2.INF
		if q == Vector2.INF or absf(q.x) > 58.0 or absf(q.y) > 58.0 or q.length() < 6.0:
			bounds_ok = false
		for r in data.ruins:
			if (r as Rect2).grow(2.5).has_point(q):
				ruins_ok = false
	check(ids.size() == places.size() and names.size() == places.size(), "hand-placed place ids and names are unique (%d places)" % places.size())
	check(kinds.has("spring") and kinds.has("cave") and kinds.has("sect"), "all three kinds exist: spring, cave, sect site")
	check(bounds_ok, "hand-placed places sit inside the map, clear of the start")
	check(ruins_ok, "hand-placed places sit clear of the ruins")
	check(disc.discover_radius == 12.0 and disc.spring_radius == 2.0 and disc.rest_cooldown > 0.0 and disc.insight > 0, "radiants loaded: discover 12 m, spring 2 m, cooldown %.1f s, insight %d" % [disc.rest_cooldown, disc.insight])
	# the graphics team's spring under Scenery is found through its name
	var scenery := main.get_node_or_null("Scenery")
	var spring_node: Node3D = scenery.get_node_or_null("Spring") as Node3D if scenery else null
	check(spring_node != null and Discoveries.kind_of_node(spring_node) == "spring", "the world's Scenery/Spring is recognised as a spring")
	var world_springs := disc.pois.filter(func(p): return p.kind == "spring" and p.node == spring_node)
	check(world_springs.size() == 1 and world_springs[0].name == "Spirit Spring", "the world spring becomes a named spring place (Spirit Spring)")
	check(disc.total_count() == places.size() + 1, "all hand-placed places plus the world spring are known (%d total)" % disc.total_count())
	# duck-typed world matcher: group, meta, name; look-alikes never match
	check(Discoveries.kind_of_node(spring_node.get_node("Water")) == "spring", "a Water child under the spring matches spring")
	var arm := Node3D.new()
	arm.name = "SpringArm3D"
	check(Discoveries.kind_of_node(arm) == "", "SpringArm3D is not mistaken for a spring")
	var fall := Node3D.new()
	fall.name = "Waterfall0"
	check(Discoveries.kind_of_node(fall) == "", "Waterfall0 is not mistaken for a spring")
	var temple := Node3D.new()
	temple.name = "Temple_01"
	check(Discoveries.kind_of_node(temple) == "sect", "a Temple_01 node is a sect site")
	var cave := Node3D.new()
	cave.name = "CaveMouth"
	check(Discoveries.kind_of_node(cave) == "cave", "a CaveMouth node is a cave")
	var rock := Node3D.new()
	rock.name = "Rock"
	rock.set_meta("poi_kind", "cave")
	check(Discoveries.kind_of_node(rock) == "cave", "meta poi_kind is honoured")
	var pool := Node3D.new()
	pool.name = "Pool"
	root.add_child(pool)
	pool.add_to_group("water")
	check(Discoveries.kind_of_node(pool) == "spring", "group water is a spring")
	root.remove_child(pool)
	arm.free()
	fall.free()
	temple.free()
	cave.free()
	rock.free()
	pool.free()
	# marker types and glyphs
	check(data.types.has("poi_spring") and data.types.has("poi_cave") and data.types.has("poi_sect"), "the three discovery marker types are loaded")
	check(MapArt.glyph_of(data, "poi_spring") == "spring" and MapArt.glyph_of(data, "poi_cave") == "cave" and MapArt.glyph_of(data, "poi_sect") == "sect", "each discovery kind has its own ink glyph")
	check(MapArt.glyph_of(data, "poi_hint") == "query" and data.types.has("poi_hint"), "the faint Spirit Sense '?' hint type has its own query glyph")
	check(not data.type_list.has("poi_hint"), "the temporary '?' hint is not a legend row")
	check(MapArt._glyphs.has("spring") and MapArt._glyphs.has("cave") and MapArt._glyphs.has("sect") and MapArt._glyphs.has("query"), "the discovery glyphs are built and triangulate")
	for t in ["poi_spring", "poi_cave", "poi_sect"]:
		check(not MapArt.glyph_of(data, t).is_empty(), "glyph for %s is present" % t)
	# hidden until found
	check(data.extra.filter(func(m): return str(m.id).begins_with("poi:") or str(m.id).begins_with("hint:")).is_empty(), "no place is on the maps before it is found")
	var legend_line := "Discoveries 0/%d" % disc.total_count()
	check(full.discoveries_label != null and full.discoveries_label.text == legend_line, "the scroll legend shows '%s'" % legend_line)
	check(full.discoveries_label != null and full.legend.is_ancestor_of(full.discoveries_label), "the Discoveries line sits inside the scroll legend")
	check(mini.extra_radius("poi_hint") > 0.0 and WorldMap.extra_scale("poi_hint") > 0.0, "hint marks have minimap and scroll sizes")

	# --- 2. hidden until within 12 m: banner, glyph marker, insight, persistence
	var events: Array = []
	disc.poi_discovered.connect(func(id: String, nm: String, kind: String) -> void: events.append([id, nm, kind]))
	var prog := root.get_node_or_null("Progression")
	var xp_events: Array = []
	if prog and prog.has_signal("xp_gained"):
		prog.connect("xp_gained", func(amount: int, source: String, _at: Vector3) -> void: xp_events.append([amount, source]))
	var target := _find_poi(disc, "rillmint_spring")
	check(target != null and target.kind == "spring" and target.name == "Rill-mint Spring", "Rill-mint Spring is a hand-placed spring")
	if target == null:
		quit(1)
		return
	# 13 m away: still hidden
	_place(player, terrain, -18.0, 17.0)
	_advance(disc, 0.6)
	check(not target.discovered and events.is_empty(), "a place 13 m away stays hidden")
	check(data.extra.filter(func(m): return str(m.id) == "poi:" + target.id).is_empty(), "no map marker appears while hidden")
	# 11.6 m away: discovered
	_place(player, terrain, -18.0, 18.4)
	_advance(disc, 0.3)
	check(target.discovered, "walking within 12 m discovers the spring")
	check(events.size() == 1 and events[0][0] == target.id and events[0][1] == target.name and events[0][2] == "spring", "poi_discovered fires once with id, name and kind")
	check(disc.banner != null and disc.banner.visible and disc.banner_label.text == target.name, "a calligraphy banner shows the place name")
	check(disc.banner_label.get_theme_font("font") is Font and disc.banner_top.text.contains("DISCOVERED"), "the banner is lettered in the map calligraphy (%s)" % disc.banner_top.text)
	var mark: MapData.Mark = null
	for m in data.extra:
		if m.id == "poi:" + target.id:
			mark = m
	check(mark != null and mark.type == "poi_spring" and mark.label == target.name and mark.pos.distance_to(Vector2(-18, 30)) < 0.01, "the discovered spring gets its own ink marker (poi_spring) on both maps")
	check(disc.last_toast.contains(target.name), "discovering shows a toast through the Interactor (%s)" % disc.last_toast)
	var insight_ok := false
	if prog and prog.has_method("add_xp"):
		var mult := float(prog.call("mult", "xp_gain")) if prog.has_method("mult") else 1.0
		var want := roundi(float(disc.insight) * mult)
		insight_ok = xp_events.any(func(e): return int(e[0]) == want and str(e[1]) == "discover_poi")
	else:
		insight_ok = not disc._grant_insight(target)
	check(insight_ok, "insight is granted per discovery through the duck-typed progression call")
	check(full.discoveries_label.text == "Discoveries 1/%d" % disc.total_count(), "the legend line updates to 'Discoveries 1/%d'" % disc.total_count())
	var cfg := ConfigFile.new()
	check(cfg.load(ProjectSettings.globalize_path(TEST_CFG)) == OK and bool(cfg.get_value("discovered", target.id, false)), "the found spring is saved in the cfg")
	# leaving and returning does not fire again
	_place(player, terrain, -30.0, 0.0)
	_advance(disc, 0.3)
	_place(player, terrain, -18.0, 18.4)
	_advance(disc, 0.3)
	check(events.size() == 1, "returning to a discovered place does not trigger again")
	# reload path: a forgotten in-memory marker comes back from the cfg
	data.remove_marker(target.mark)
	target.mark = null
	target.discovered = false
	disc.load_cfg()
	check(target.discovered and target.mark != null and data.extra.has(target.mark), "load_cfg restores the found place and its marker")

	# --- 3. Spirit Sense reveals hidden places as a faint '?'
	var hermitage := _find_poi(disc, "quiet_tide_hermitage")
	check(hermitage != null and hermitage.kind == "sect", "Quiet Tide Hermitage is a hand-placed sect site")
	if hermitage == null:
		quit(1)
		return
	_place(player, terrain, 25.0, 10.0)
	_advance(disc, 0.2)
	check(not hermitage.discovered, "a place 15 m away stays hidden before Spirit Sense")
	check(sense.cast(), "Spirit Sense casts")
	check(disc.hint_count() == 1 and hermitage.hint != null, "Spirit Sense hints the hidden place 15 m away")
	check(not hermitage.discovered, "the '?' hint does not discover the sect site by itself")
	var hint_mark: MapData.Mark = hermitage.hint
	check(hint_mark != null and hint_mark.type == "poi_hint" and hint_mark.label == "" and hint_mark.pos.distance_to(Vector2(40, 10)) < 0.01, "the hint is a faint '?' marker at the place, unlabelled")
	check(data.types["poi_hint"].color.a < 0.7 and mini.extra_radius("poi_hint") < mini.extra_radius("poi_sect"), "the hint is fainter and smaller than a found-place glyph")
	# the hint fades after hint_time when never found
	_advance(disc, disc.hint_time + 0.5)
	check(disc.hint_count() == 0 and hermitage.hint == null, "the '?' hint fades after hint_time")
	check(not hermitage.discovered and events.size() == 1, "the place is still hidden once its hint fades")
	# cast again, then walk in: found, hint replaced by the sect glyph
	sense.cooldown = 0.0
	check(sense.cast() and disc.hint_count() == 1, "a second cast hints it again")
	_place(player, terrain, 29.0, 10.0)
	_advance(disc, 0.3)
	check(hermitage.discovered and events.size() == 2 and events[1][2] == "sect", "walking within 12 m discovers the hinted sect site")
	check(disc.hint_count() == 0 and data.extra.filter(func(m): return m.type == "poi_hint").is_empty(), "the '?' hint is removed when the place is found")
	var sect_mark: MapData.Mark = null
	for m in data.extra:
		if m.id == "poi:" + hermitage.id:
			sect_mark = m
	check(sect_mark != null and sect_mark.type == "poi_sect" and MapArt.glyph_of(data, sect_mark.type) == "sect", "the found sect site draws with the sect glyph")
	check(full.discoveries_label.text == "Discoveries 2/%d" % disc.total_count(), "the legend line counts both discoveries")
	# casting again over nothing hidden nearby hints nothing
	sense.cooldown = 0.0
	sense.cast()
	check(disc.hint_count() == 0, "found places and out-of-range places are not hinted")

	# --- 3b. a temple the world adds later is found by rescan
	var fake_temple := Node3D.new()
	fake_temple.name = "Temple_of_Test"
	main.add_child(fake_temple)
	fake_temple.global_position = Vector3(-45, 0, -45)
	disc.rescan()
	var added := disc.pois.filter(func(p): return p.kind == "sect" and p.node == fake_temple)
	check(added.size() == 1 and disc.total_count() == places.size() + 2, "rescan() finds a newly built Temple node and keeps the rest (%d total)" % disc.total_count())
	check(disc.discovery_count() == 2, "rescan() keeps the already-found places")
	main.remove_child(fake_temple)
	fake_temple.free()
	disc.rescan()
	check(disc.total_count() == places.size() + 1 and disc.discovery_count() == 2, "removing the temple and rescanning restores the total")

	# --- 4. sitting at a spring restores health/qi with a cooldown (duck-typed)
	Game.vitals().reset()
	Game.vitals().health = 20.0
	Game.vitals().changed.emit()
	disc.rest_cooldown_left = 0.0
	var rested_events: Array = []
	disc.rested.connect(func(kind: String) -> void: rested_events.append(kind))
	_place(player, terrain, -18.0, 30.5)
	_advance(disc, 0.3)
	var healed := float(Game.vitals().health)
	check(healed > 20.0 and is_equal_approx(healed, minf(100.0, 20.0 + disc.spring_heal)), "sitting within 2 m of a spring restores health (%.1f -> %.1f)" % [20.0, healed])
	check(disc.rest_cooldown_left > disc.rest_cooldown - 0.5 and disc.rest_cooldown_left <= disc.rest_cooldown, "the rest starts its cooldown (%.2f s left)" % disc.rest_cooldown_left)
	check(rested_events == ["spring"], "rested fires with the spring kind")
	# inside the cooldown: no second restore
	Game.vitals().health = 20.0
	Game.vitals().changed.emit()
	_advance(disc, 1.0)
	check(is_equal_approx(float(Game.vitals().health), 20.0), "the cooldown blocks another restore while it runs")
	# qi through a duck-typed node (Spells): same restore, qi_changed emitted
	var spells := FakeSpells.new()
	spells.name = "Spells"
	root.add_child(spells)
	var qi_events: Array = []
	spells.qi_changed.connect(func(q: float, mx: float) -> void: qi_events.append([q, mx]))
	disc.rest_cooldown_left = 0.0
	_advance(disc, 0.25)
	check(Game.vitals().health > 20.0, "health is restored again once the cooldown ends")
	check(is_equal_approx(spells.qi, 10.0 + disc.spring_qi) and qi_events.size() == 1 and is_equal_approx(float(qi_events[0][1]), 100.0), "a duck-typed qi API is restored too (%.1f -> %.1f)" % [10.0, spells.qi])
	root.remove_child(spells)
	spells.free()
	# a place 3 m from the spring does not rest
	Game.vitals().reset()
	Game.vitals().health = 20.0
	disc.rest_cooldown_left = 0.0
	_place(player, terrain, -18.0, 33.0)
	_advance(disc, 0.4)
	check(is_equal_approx(float(Game.vitals().health), 20.0), "resting needs to be within 2 m of the spring")
	Game.vitals().reset()

	# --- 5. per-frame cost: fixed delta, no allocations, under 0.3 ms
	_place(player, terrain, 0.0, 0.0)
	disc.rest_cooldown_left = 0.0
	_advance(disc, 0.4)
	var objs := Performance.get_monitor(Performance.OBJECT_COUNT)
	var t0 := Time.get_ticks_usec()
	for i in 600:
		disc.step(0.001)
	var per := (Time.get_ticks_usec() - t0) / 600.0 / 1000.0
	check(Performance.get_monitor(Performance.OBJECT_COUNT) == objs, "Discoveries.step allocates no objects")
	check(per < 0.3, "Discoveries.step costs < 0.3 ms a frame (%.4f ms)" % per)

	_rm(TEST_CFG)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
