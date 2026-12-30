class_name SpiritSense
extends Node3D
## "Spirit Sense": press the spirit_sense action (V) and a jade ripple of light spreads
## over the ground from the cultivator's feet. As the ring passes, pickups (group
## "pickup"), living enemies (group "enemy") and unattuned spirit arrays within RANGE get a
## soft see-through jade light pillar in the world for GLOW_TIME and a temporary jade ink
## mark on the minimap and the scroll for MARK_TIME, each kind keeping its own glyph (herb,
## beast, demon, spirit array). COOLDOWN seconds between casts, shown on a small dial under
## the minimap. If the game exposes a duck-typed qi API (a node with a numeric qi property
## and spend_qi/spend_spirit/spend_energy/spend: vitals, backend state, player, the Spells
## system), the cast costs QI_COST; otherwise it is free. Created by MapUI.install.

signal sensed(count: int)

const SENSE_ACTION := "spirit_sense"
const RIPPLE_TIME := 1.2
const RANGE := 35.0
const GLOW_TIME := 8.0
const MARK_TIME := 60.0
const COOLDOWN := 12.0
const QI_COST := 10.0
const MAX_GLOWS := 32
const RIPPLE_SUBDIV := 48
const RIPPLE_HALF := 37.0
const BEAM_W := 1.5
const BEAM_H := 3.2
const JADE := Color(0.42, 0.93, 0.78)
const RIPPLE_SHADER := "res://shaders/spirit_ripple.gdshader"

## The light pillar: a billboarded soft jade beam, additive and depth-write free so it
## stays translucent and never sorts badly against the world.
const BEAM_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
uniform vec3 tint : source_color = vec3(0.42, 0.93, 0.78);
uniform float strength = 1.0;
const float BEAM_W = 1.5;
const float BEAM_H = 3.2;
varying vec2 beam;
void vertex() {
	beam = vec2(VERTEX.x / (BEAM_W * 0.5), clamp(VERTEX.y / BEAM_H + 0.5, 0.0, 1.0));
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}
void fragment() {
	float x = beam.x;
	float up = 1.0 - beam.y;
	float soft = 1.0 - smoothstep(0.0, 1.0, abs(x));
	float core = exp(-x * x * 5.0);
	float vert = smoothstep(0.0, 0.12, up) * (1.0 - smoothstep(0.32, 1.0, up));
	float pulse = 0.84 + 0.16 * sin(TIME * 2.2 + up * 6.0);
	float glow = soft * core * vert * pulse * strength;
	ALBEDO = tint * (0.75 + 0.35 * glow);
	ALPHA = clamp(glow, 0.0, 1.0);
}
"""

var world: Node3D
var player: Node3D
var data: MapData
var minimap: Minimap
var terrain: Terrain3D
var cooldown := 0.0
var rippling := false
var ripple_progress := 0.0
var cast_count := 0
var sensed_total := 0

var _dial_step := -1
var _dial_ready := false
var _prune_tick := 0.0
var _cast_sensed := 0

# Ripple mesh (built once, heights resampled from the terrain on each cast).
var _ripple: MeshInstance3D
var _ripple_mesh: ArrayMesh
var _ripple_mat: ShaderMaterial
var _ripple_verts := PackedVector3Array()
var _ripple_uvs := PackedVector2Array()
var _ripple_indices := PackedInt32Array()

# Targets gathered at cast time (parallel arrays, no allocations while the ring runs).
var _t_nodes: Array[Node3D] = []
var _t_pos := PackedVector2Array()
var _t_dist := PackedFloat32Array()
var _t_kind := PackedByteArray()
var _t_done := PackedByteArray()
var _t_keys: Array[int] = []
var _t_ids: Array[String] = []

# Glow pillar pool (fixed size MAX_GLOWS, created once, reused).
var _glow_nodes: Array[MeshInstance3D] = []
var _glow_mats: Array[ShaderMaterial] = []
var _glow_left: Array[float] = []
var _glow_targets: Array[Node3D] = []
var _glow_base: Array[Vector3] = []

# Temporary map ink marks (type "sense", data.extra), each tracked with its time left.
var _mark_objs: Array[MapData.Mark] = []
var _mark_left: Array[float] = []
var _mark_nodes: Array[Node3D] = []
var _mark_keys: Array[int] = []
var _mark_kinds: Array[int] = []
var _mark_ids: Array[String] = []

func setup(world_node: Node3D, who: Node3D, map_data: MapData, mini: Minimap) -> void:
	world = world_node
	player = who
	data = map_data
	minimap = mini
	name = "SpiritSense"
	terrain = world.get_node_or_null("Terrain") as Terrain3D if world else null
	_build_glow_pool()
	_build_ripple()
	_update_dial()

# ---------------------------------------------------------------- pool and mesh

func _build_glow_pool() -> void:
	var mesh := QuadMesh.new()
	mesh.size = Vector2(BEAM_W, BEAM_H)
	var sh := Shader.new()
	sh.code = BEAM_SHADER
	for i in MAX_GLOWS:
		var mat := ShaderMaterial.new()
		mat.shader = sh
		mat.set_shader_parameter("tint", JADE)
		mat.set_shader_parameter("strength", 0.0)
		var mi := MeshInstance3D.new()
		mi.name = "Glow%02d" % i
		mi.mesh = mesh
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = false
		add_child(mi)
		_glow_nodes.append(mi)
		_glow_mats.append(mat)
		_glow_left.append(0.0)
		_glow_targets.append(null)
		_glow_base.append(Vector3.ZERO)

func _build_ripple() -> void:
	var sh := load(RIPPLE_SHADER) as Shader
	_ripple_mat = ShaderMaterial.new()
	_ripple_mat.shader = sh
	_ripple_mat.set_shader_parameter("tint", JADE)
	_ripple_mat.set_shader_parameter("half_size", RIPPLE_HALF)
	_ripple_mat.set_shader_parameter("max_radius", RANGE)
	_ripple_mat.set_shader_parameter("progress", 0.0)
	_ripple_mat.set_shader_parameter("fade", 1.0)
	_ripple_mesh = ArrayMesh.new()
	_ripple = MeshInstance3D.new()
	_ripple.name = "Ripple"
	_ripple.mesh = _ripple_mesh
	_ripple.material_override = _ripple_mat
	_ripple.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ripple.top_level = true
	_ripple.visible = false
	add_child(_ripple)
	var n := RIPPLE_SUBDIV
	var span := RIPPLE_HALF * 2.0
	var step := span / float(n)
	var row := n + 1
	for z in row:
		var vz := -RIPPLE_HALF + z * step
		for x in row:
			var vx := -RIPPLE_HALF + x * step
			_ripple_verts.append(Vector3.ZERO)
			_ripple_uvs.append(Vector2((vx + RIPPLE_HALF) / span, (vz + RIPPLE_HALF) / span))
	for z in n:
		for x in n:
			var a := z * row + x
			var b := a + 1
			var c := a + row
			var d := c + 1
			_ripple_indices.append(a)
			_ripple_indices.append(c)
			_ripple_indices.append(b)
			_ripple_indices.append(b)
			_ripple_indices.append(c)
			_ripple_indices.append(d)

func _ground_at(x: float, z: float) -> float:
	if terrain and terrain.data:
		var g := terrain.data.get_height(Vector3(x, 0.0, z))
		if is_finite(g):
			return g
	if is_instance_valid(player):
		return player.global_position.y
	return 0.0

# ---------------------------------------------------------------- casting

func ready() -> bool:
	return cooldown <= 0.0

## Tries to sense. False when cooling down, dead, or the qi API refused the cost.
func cast() -> bool:
	if cooldown > 0.0:
		return false
	if not is_instance_valid(player) or Game.vitals().dead:
		return false
	if not _spend_qi():
		_notify("Your spirit energy is too still to sense.")
		Game.sfx("ui_error")
		return false
	cooldown = COOLDOWN
	cast_count += 1
	_cast_sensed = 0
	Game.sfx("ui_open")
	_collect_targets()
	_begin_ripple()
	if data and data.discoveries:
		data.discoveries.reveal_hints(player.global_position, RANGE)
	return true

## Tries to spend `cost` from one node exposing a qi API.
## Returns 1 when spent, 0 when the node has the API but cannot pay, -1 when it has none.
static func spend_qi_from(node: Object, cost: float) -> int:
	if node == null:
		return -1
	var method := ""
	if node.has_method("spend_qi"):
		method = "spend_qi"
	elif node.has_method("spend_spirit"):
		method = "spend_spirit"
	elif node.has_method("spend_energy"):
		method = "spend_energy"
	var has_qi := "qi" in node
	if method == "":
		if has_qi and node.has_method("spend"):
			method = "spend"
		else:
			return -1
	if has_qi:
		var cur = node.get("qi")
		if (cur is float or cur is int) and float(cur) + 0.0001 < cost:
			return 0
	var result = node.call(method, cost)
	if result is bool:
		return 1 if result else 0
	return 1

## The cast costs qi only when the vitals, backend state, player or the spells system
## exposes a qi API.
func _spend_qi() -> bool:
	var checks: Array = [Game.vitals(), Game.state(), player, get_tree().root.get_node_or_null("Spells")]
	var g: Script = load("res://scripts/game.gd")
	if g.has_method("spells"):
		var sp = g.call("spells")
		if sp is Node and not checks.has(sp):
			checks.append(sp)
	for node in checks:
		if not (node is Object):
			continue
		var r := spend_qi_from(node, QI_COST)
		if r == 0:
			return false
		if r == 1:
			return true
	return true

func _notify(text: String) -> void:
	if not is_instance_valid(player):
		return
	var hands := player.get_node_or_null("Interactor")
	if hands and hands.has_method("show_toast"):
		hands.call("show_toast", text)

func _collect_targets() -> void:
	_t_nodes.clear()
	_t_pos.clear()
	_t_dist.clear()
	_t_kind.clear()
	_t_done.clear()
	_t_keys.clear()
	_t_ids.clear()
	if not is_instance_valid(player):
		return
	var origin := player.global_position
	var ox := origin.x
	var oz := origin.z
	var r2 := RANGE * RANGE
	var tree := get_tree()
	for p in tree.get_nodes_in_group("pickup"):
		if p is Node3D and p.is_inside_tree():
			var n := p as Node3D
			var q := n.global_position
			var dx := q.x - ox
			var dz := q.z - oz
			var d2 := dx * dx + dz * dz
			if d2 <= r2:
				_add_target(n, Vector2(q.x, q.z), sqrt(d2), 0, "")
	for e in tree.get_nodes_in_group("enemy"):
		if e is Node3D and e.is_inside_tree():
			var n := e as Node3D
			if _enemy_dead(n):
				continue
			var q := n.global_position
			var dx := q.x - ox
			var dz := q.z - oz
			var d2 := dx * dx + dz * dz
			if d2 <= r2:
				_add_target(n, Vector2(q.x, q.z), sqrt(d2), 1, "")
	if data and data.travel:
		var ft := data.travel
		var at := Vector2(ox, oz)
		for a in ft.arrays:
			var id := str(a.id)
			if ft.attuned.has(id):
				continue
			var ap: Vector2 = a.pos
			var d2 := ap.distance_squared_to(at)
			if d2 <= r2:
				var node: Node3D = null
				if a.node is Node3D:
					node = a.node as Node3D
				_add_target(node, ap, sqrt(d2), 2, id)

func _add_target(node: Node3D, pos: Vector2, dist: float, kind: int, id: String) -> void:
	_t_nodes.append(node)
	_t_pos.append(pos)
	_t_dist.append(dist)
	_t_kind.append(kind)
	_t_done.append(0)
	_t_ids.append(id)
	if node != null:
		_t_keys.append(node.get_instance_id())
	elif kind == 2:
		_t_keys.append(-absi(id.hash()) - 1)
	else:
		_t_keys.append(-int(pos.x * 100.0) * 100000 - int(pos.y * 100.0) - 1)

static func _enemy_dead(e: Node) -> bool:
	if "state" in e and str(e.get("state")) == "dead":
		return true
	if "health" in e:
		var h = e.get("health")
		if (h is float or h is int) and float(h) <= 0.0:
			return true
	return false

func _begin_ripple() -> void:
	var c := player.global_position
	var origin_x := c.x
	var origin_z := c.z
	var n := RIPPLE_SUBDIV
	var span := RIPPLE_HALF * 2.0
	var step := span / float(n)
	var row := n + 1
	for z in row:
		var gz := -RIPPLE_HALF + z * step
		var wz := origin_z + gz
		for x in row:
			var gx := -RIPPLE_HALF + x * step
			_ripple_verts[z * row + x] = Vector3(gx, _ground_at(origin_x + gx, wz) + 0.12, gz)
	_ripple_mesh.clear_surfaces()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _ripple_verts
	arrays[Mesh.ARRAY_TEX_UV] = _ripple_uvs
	arrays[Mesh.ARRAY_INDEX] = _ripple_indices
	_ripple_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_ripple.global_position = Vector3(origin_x, 0.0, origin_z)
	ripple_progress = 0.0
	_ripple_mat.set_shader_parameter("progress", 0.0)
	_ripple_mat.set_shader_parameter("fade", 1.0)
	_ripple.visible = true
	rippling = true

# ---------------------------------------------------------------- per-frame

func _process(delta: float) -> void:
	step(delta)

## Advances the cooldown, ripple, glow pillars and ink marks by `delta` seconds. Tests call
## this directly (with _process turned off) so timing checks are deterministic.
func step(delta: float) -> void:
	if cooldown > 0.0:
		cooldown = maxf(0.0, cooldown - delta)
	_update_dial()
	if rippling:
		_step_ripple(delta)
	_step_glows(delta)
	_step_marks(delta)

func _update_dial() -> void:
	if minimap == null:
		return
	var c := maxf(cooldown, 0.0)
	var q := int(round(c / COOLDOWN * 72.0))
	var is_ready := c <= 0.0
	if q == _dial_step and is_ready == _dial_ready:
		return
	_dial_step = q
	_dial_ready = is_ready
	minimap.set_sense_cooldown(c, COOLDOWN)

func _step_ripple(delta: float) -> void:
	ripple_progress += delta / RIPPLE_TIME
	if ripple_progress >= 1.0:
		ripple_progress = 1.0
	_ripple_mat.set_shader_parameter("progress", ripple_progress)
	var front: float = ripple_progress * RANGE
	var finished: bool = ripple_progress >= 1.0
	var count := _t_dist.size()
	var i := 0
	while i < count:
		if _t_done[i] == 0 and (_t_dist[i] <= front or finished):
			_t_done[i] = 1
			_hit_target(i)
		i += 1
	if finished:
		rippling = false
		_ripple.visible = false
		sensed.emit(_cast_sensed)

func _hit_target(i: int) -> void:
	var node := _t_nodes[i]
	var kind := _t_kind[i]
	if kind != 2 and not is_instance_valid(node):
		return
	if node != null and is_instance_valid(node) and not node.is_inside_tree():
		return
	if kind == 1 and node != null and is_instance_valid(node) and _enemy_dead(node):
		return
	var pos := _t_pos[i]
	var mark_type := MapData.sense_type_for(kind, kind == 1 and node != null and MapData.is_elite(node))
	_add_mark(_t_keys[i], node, pos, kind, _t_ids[i], mark_type)
	_start_glow(node, pos, kind)
	_cast_sensed += 1
	sensed_total += 1

func _add_mark(key: int, node: Node3D, pos: Vector2, kind: int, arr_id: String, mark_type: String) -> void:
	if data == null:
		return
	var i := 0
	while i < _mark_objs.size():
		if _mark_keys[i] == key:
			_mark_left[i] = MARK_TIME
			if node != null:
				_mark_nodes[i] = node
			return
		i += 1
	var m := data.add_marker(mark_type, Vector3(pos.x, 0.0, pos.y), "", "sense:%d" % key)
	m.node = node
	_mark_objs.append(m)
	_mark_left.append(MARK_TIME)
	_mark_nodes.append(node)
	_mark_keys.append(key)
	_mark_kinds.append(kind)
	_mark_ids.append(arr_id)

func _start_glow(node: Node3D, pos: Vector2, kind: int) -> void:
	var count := _glow_nodes.size()
	if count == 0:
		return
	var slot := 0
	var best_left := INF
	var i := 0
	while i < count:
		if _glow_left[i] <= 0.0:
			slot = i
			best_left = -1.0
			break
		if _glow_left[i] < best_left:
			best_left = _glow_left[i]
			slot = i
		i += 1
	var base := Vector3(pos.x, _ground_at(pos.x, pos.y), pos.y)
	var live: Node3D = null
	if kind != 2 and not is_instance_valid(node):
		return
	if node != null and is_instance_valid(node) and node.is_inside_tree():
		live = node
		base = node.global_position
	_glow_targets[slot] = live
	_glow_base[slot] = base
	_glow_left[slot] = GLOW_TIME
	_glow_nodes[slot].global_position = base + Vector3(0.0, BEAM_H * 0.5, 0.0)
	_glow_mats[slot].set_shader_parameter("strength", 0.0)
	_glow_nodes[slot].visible = true

func _step_glows(delta: float) -> void:
	var count := _glow_nodes.size()
	var i := 0
	while i < count:
		var left := _glow_left[i]
		if left > 0.0:
			left -= delta
			_glow_left[i] = left
			if left <= 0.0:
				_glow_nodes[i].visible = false
				_glow_targets[i] = null
				_glow_mats[i].set_shader_parameter("strength", 0.0)
			else:
				var target := _glow_targets[i]
				if target != null and is_instance_valid(target) and target.is_inside_tree():
					_glow_base[i] = target.global_position
				var base := _glow_base[i]
				_glow_nodes[i].global_position = base + Vector3(0.0, BEAM_H * 0.5, 0.0)
				var fin := clampf((GLOW_TIME - left) / 0.25, 0.0, 1.0)
				var fout := clampf(left / 0.9, 0.0, 1.0)
				_glow_mats[i].set_shader_parameter("strength", fin * fout)
		i += 1

func _step_marks(delta: float) -> void:
	var count := _mark_objs.size()
	if count == 0:
		return
	var prune := false
	_prune_tick -= delta
	if _prune_tick <= 0.0:
		_prune_tick = 0.25
		prune = true
	var i := count - 1
	while i >= 0:
		var left := _mark_left[i] - delta
		_mark_left[i] = left
		if left <= 0.0:
			_drop_mark(i)
			i -= 1
			continue
		if prune:
			var node := _mark_nodes[i]
			var kind := _mark_kinds[i]
			if kind != 2:
				if not is_instance_valid(node):
					_drop_mark(i)
					i -= 1
					continue
			elif node != null and not is_instance_valid(node):
				_drop_mark(i)
				i -= 1
				continue
			if kind == 1 and node != null and is_instance_valid(node) and _enemy_dead(node):
				_drop_mark(i)
				i -= 1
				continue
			if kind == 2 and data and data.travel and _mark_ids[i] != "" and data.travel.attuned.has(_mark_ids[i]):
				_drop_mark(i)
				i -= 1
				continue
		i -= 1

func _drop_mark(i: int) -> void:
	var m := _mark_objs[i]
	if data != null:
		data.remove_marker(m)
	_mark_objs.remove_at(i)
	_mark_left.remove_at(i)
	_mark_nodes.remove_at(i)
	_mark_keys.remove_at(i)
	_mark_kinds.remove_at(i)
	_mark_ids.remove_at(i)

# ---------------------------------------------------------------- queries (tests, HUD)

func mark_count() -> int:
	return _mark_objs.size()

func glow_pool_size() -> int:
	return _glow_nodes.size()

func active_glows() -> int:
	var n := 0
	var i := 0
	while i < _glow_left.size():
		if _glow_left[i] > 0.0:
			n += 1
		i += 1
	return n

func pending_count() -> int:
	return _t_dist.size()

func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.is_action_pressed(SENSE_ACTION):
		if not UiScreen.any_open(get_tree(), self) and not Game.vitals().dead and not get_tree().paused:
			cast()
		get_viewport().set_input_as_handled()
