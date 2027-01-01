class_name SectTemple
extends Node3D
## Ruined mountain sect compound: a three-tier pavilion/pagoda at the edge of the play
## area, a paifang mountain gate over the old stone path, warm stone lanterns along the
## path, broken columns and a circular meditation dais. Everything is procedural
## (merged per-material ArrayMeshes, 5 draw calls), seeded and deterministic, uses
## Materials.get_material, and keeps its collision to small box/cylinder shapes placed
## clear of ruin rects, loot, the spring, the track and the start.
##
## The stone reads as old pale carved granite/limestone: the library "stone_carved" material
## uses the carved_stone scan (CC0 rock_08, 2 m real size) with its own warm albedo tinted
## about 0.85 (mean albedo 0.35-0.45), and the temple copies it with
## vertex_color_use_as_albedo, so each stone vertex carries a baked weathering colour: little
## moss only at the foot, on up-facing ledges and on the shaded north (-Z) side with a noisy
## edge, plus foot grime. Column drums, fallen drums, dais steps and paving slabs meet at
## geometric joints (recessed stone_dark grooves, slab gaps over a dark backing), never a
## texture line. Every merged mesh is indexed before the LOD chain is generated and
## _weather_mesh keeps those LODs when it bakes the vertex colours. The weathering strength is
## the one preset-dependent feature: the node joins the "graphics_options" group and re-bakes
## on apply_preset (never a per-frame cost).
##
## Frozen-team interface: static build(world, terrain, rects) -> Node3D (child "SectTemple").

const SEED := 9100
const STONE_KIND := "stone_carved"
const STONE_TINT := Color(0.85, 0.84, 0.82)
const STONE_DARK_TINT := Color(0.74, 0.73, 0.71)
const MOSS_TINT := Color(0.48, 0.60, 0.34)
const JOINT_DEPTH := 0.032
const JOINT_HALF := 0.017
const SLAB_GAP := 0.03
const WOOD_TINT := Color(0.38, 0.21, 0.14)
const ROOF_TINT := Color(0.20, 0.32, 0.34)
const BRONZE_TINT := Color(0.44, 0.33, 0.17)
# Bronze disc inlaid in the dais (its own material, vertex-coloured): dark aged bronze
# like an old brown-olive vessel, rim and studs dark brown (~0.27, 0.20, 0.11) with only
# worn bevel edges a little lighter, and dark muted verdigris (~0.17, 0.26, 0.19) only in
# patches in the recessed field so the bronze still shows through most of it.
const BRONZE_DISC_RIM := Color(0.185, 0.12, 0.015)
const BRONZE_DISC_WORN := Color(0.22, 0.15, 0.03)
const BRONZE_DISC_RECESS := Color(0.11, 0.24, 0.15)
# Verdigris patches in the disc's recessed field: [angle deg, radius m, patch radius m].
const BRONZE_DISC_PATCHES := [
	[8.0, 0.62, 0.20], [72.0, 0.44, 0.21], [138.0, 0.64, 0.17],
	[198.0, 0.36, 0.20], [252.0, 0.58, 0.19], [308.0, 0.42, 0.18],
]
const GLOW_TINT := Color(1.0, 0.64, 0.30)

const DAY_HALO := 0.06
const NIGHT_HALO := 0.48
const HALO_COLOR := Color(1.0, 0.50, 0.17)

## Vertex-colour tints of the stone weathering (sRGB; converted to linear once at setup).
## Moss greener than red reads as growth, dirt warmer and darker reads as ground grime.
const MOSS_VERTEX := Color(0.42, 0.60, 0.28)
const DIRT_VERTEX := Color(0.46, 0.38, 0.29)

static var _halo_tex: ImageTexture
static var _disc_lum_tex: ImageTexture

const PAGODA_TIERS := 3
const GATE_HALF := 3.2
const GATE_PILLAR := 1.05
const LANTERN_SLOTS := [
	[-34.0, -1], [-34.0, 1], [-20.0, -1], [-20.0, 1],
	[0.0, -1], [0.0, 1], [20.0, -1], [20.0, 1],
	[36.0, -1], [36.0, 1],
	[-46.0, -1], [-46.0, 1], [46.0, -1], [46.0, 1],
	[-12.0, -1], [-12.0, 1], [12.0, -1], [12.0, 1],
]
const DAIS_SLOTS := [
	[16.0, 12.0], [-16.0, 10.0], [22.0, -8.0], [-20.0, -2.0],
	[10.0, 22.0], [-10.0, 24.0], [24.0, 20.0], [-26.0, 16.0],
	[12.0, -20.0], [-14.0, -22.0],
]

var terrain: Terrain3D
var rects: Array[Rect2] = []
var pagoda_position := Vector3.ZERO
var gate_position := Vector3.ZERO
var dais_position := Vector3.ZERO
var bell_position := Vector3.ZERO
var lantern_count := 0
var column_count := 0
var joint_count := 0
var slab_joints: Array[Dictionary] = []
var build_ms := 0.0

var _tools: Dictionary = {}
var _collider_body: StaticBody3D
var halo_material: StandardMaterial3D
var _halos: Array[MeshInstance3D] = []
var _clock := 0.0
var _night := -1.0
var _loot: Array[Vector2] = []
var _spring := Vector2.INF
var _rng := RandomNumberGenerator.new()
var _gate_xf := Transform3D.IDENTITY
var _gate_pillars: Array[Vector2] = []
# stone weathering (story 013): baked vertex colours, strength from the graphics preset
var _stone_strength := 1.0
var _stone_meshes: Array[MeshInstance3D] = []
var _stone_src: Dictionary = {}
var _stone_mat_cache: Dictionary = {}
var _weather_noise: FastNoiseLite
var _moss_lin := MOSS_VERTEX.srgb_to_linear()
var _dirt_lin := DIRT_VERTEX.srgb_to_linear()

# ---------------------------------------------------------------- entry

static func build(world: Node3D, terrain: Terrain3D, rects: Array[Rect2]) -> Node3D:
	var t0 := Time.get_ticks_usec()
	var old := world.get_node_or_null("SectTemple")
	if old:
		world.remove_child(old)
		old.queue_free()
	var t := SectTemple.new()
	t.name = "SectTemple"
	world.add_child(t)
	t._setup(terrain, rects)
	# Deferred so the join lands after world.gd installs GraphicsOptions: the group keeps
	# its first member (the preset node) and the temple answers apply_preset like any
	# other graphics feature.
	t.call_deferred("add_to_group", "graphics_options")
	t._build_pagoda()
	t._build_gate()
	t._build_lanterns()
	t._build_dais_and_columns()
	t._commit_meshes()
	t.build_ms = (Time.get_ticks_usec() - t0) / 1000.0
	return t

func _setup(terrain_: Terrain3D, rects_: Array[Rect2]) -> void:
	terrain = terrain_
	rects = rects_
	_rng.seed = SEED
	for rec in Loot.placed.values():
		var pos: Vector3 = rec.position
		_loot.append(Vector2(pos.x, pos.z))
	var sp: Variant = terrain.get_meta("scenery_spring", null)
	if sp is Array and (sp as Array).size() >= 2:
		_spring = Vector2(float(sp[0]), float(sp[1]))
	else:
		var sc := get_parent().get_node_or_null("Scenery")
		if sc and "spring_position" in sc:
			var s: Vector3 = sc.spring_position
			_spring = Vector2(s.x, s.z)
	_collider_body = StaticBody3D.new()
	_collider_body.name = "Collision"
	add_child(_collider_body)
	_weather_noise = FastNoiseLite.new()
	_weather_noise.seed = SEED + 1
	_weather_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_weather_noise.fractal_octaves = 3

# ---------------------------------------------------------------- placement

func _ground(x: float, z: float) -> float:
	return terrain.data.get_height(Vector3(x, 0.0, z))

func _free_spot(p: Vector2, radius: float, opts := {}) -> bool:
	var bound := 58.8 - radius
	if absf(p.x) > bound or absf(p.y) > bound:
		return false
	var start := float(opts.get("start", 4.0))
	if p.length() < start + radius:
		return false
	if not bool(opts.get("ignore_track", false)):
		if absf(p.y - Dressing.track_z(p.x)) < Dressing.TRACK_HALF + radius + float(opts.get("track_gap", 0.4)):
			return false
	for l in _loot:
		if l.distance_to(p) < radius + 0.65:
			return false
	for r in rects:
		if Dressing.dist_to_rect(p, r) < radius + 0.45:
			return false
	if _spring != Vector2.INF and _spring.distance_to(p) < radius + 5.0:
		return false
	if opts.has("extra_rects"):
		for er in opts["extra_rects"]:
			if (er as Rect2).grow(radius).has_point(p):
				return false
	return true

func _track_frame(x: float) -> Transform3D:
	var z := Dressing.track_z(x)
	var slope := Dressing.track_z(x + 0.5) - Dressing.track_z(x - 0.5)
	var across := Vector2(-slope, 1.0).normalized()
	var yaw := atan2(-across.y, across.x)
	var gy := _ground(x, z)
	return Transform3D(Basis(Vector3.UP, yaw), Vector3(x, gy, z))

func _path_point(x: float, side: float, off: float) -> Vector2:
	var z := Dressing.track_z(x)
	var slope := Dressing.track_z(x + 0.5) - Dressing.track_z(x - 0.5)
	var across := Vector2(-slope, 1.0).normalized()
	return Vector2(x, z) + across * side * off

func _choose_pagoda() -> bool:
	var tries: Array[Vector2] = []
	for dx in [22.0, -22.0, 30.0, -30.0, 14.0, -14.0, 36.0, -36.0, 8.0, -8.0]:
		for z in [-51.5, -48.0, -44.0]:
			tries.append(Vector2(dx, z))
	for p in tries:
		if _free_spot(p, 6.5, {"start": 20.0}):
			pagoda_position = Vector3(p.x, _ground(p.x, p.y), p.y)
			return true
	pagoda_position = Vector3(22.0, _ground(22.0, -51.5), -51.5)
	return false

func _choose_gate() -> bool:
	for x in [-6.0, -10.0, -14.0, -18.0, 10.0, 14.0, 18.0, 22.0, 26.0, 30.0, -26.0, -30.0]:
		var xf := _track_frame(x)
		var a := xf * Vector3(-GATE_HALF, 0.0, 0.0)
		var b := xf * Vector3(GATE_HALF, 0.0, 0.0)
		var pa := Vector2(a.x, a.z)
		var pb := Vector2(b.x, b.z)
		var opts := {"ignore_track": true, "start": 6.0}
		opts["extra_rects"] = [Rect2(pagoda_position.x - 6.5, pagoda_position.z - 6.5, 13.0, 13.0)]
		if _free_spot(pa, 1.1, opts) and _free_spot(pb, 1.1, opts):
			if pa.length() < 7.0 or pb.length() < 7.0:
				continue
			_gate_xf = xf
			_gate_pillars = [pa, pb]
			gate_position = xf.origin
			return true
	_gate_xf = _track_frame(-6.0)
	gate_position = _gate_xf.origin
	_gate_pillars = [Vector2(gate_position.x - GATE_HALF, gate_position.z), Vector2(gate_position.x + GATE_HALF, gate_position.z)]
	return false

# ---------------------------------------------------------------- pagoda

func _build_pagoda() -> void:
	_choose_pagoda()
	var p := pagoda_position
	var gy := p.y
	var holder := Node3D.new()
	holder.name = "PagodaTower"
	holder.position = p
	holder.set_meta("tiers", PAGODA_TIERS)
	add_child(holder)

	# two-step stone terrace (sunk into the dune); darker base, moss along the foot
	_box("stone_dark", Vector3(p.x, gy + 0.10, p.z), Vector3(10.0, 1.6, 10.0))
	_box("stone", Vector3(p.x, gy + 0.9 + 0.225, p.z), Vector3(8.4, 0.45, 8.4))
	_moss_clumps(p.x, p.z, gy, 5.08, 22, 0.28)
	_moss_clumps(p.x, p.z, gy, 4.42, 14, 0.2, 0.45)
	_moss_clumps(p.x, p.z + 5.55, gy, 1.9, 6, 0.18)
	# rim blocks around the lower terrace edge
	for s in 4:
		var a := float(s) * PI * 0.5
		var off := Vector3(sin(a), 0.0, cos(a))
		var tangent := Vector3(cos(a), 0.0, -sin(a))
		for k in [-1.0, -0.33, 0.33, 1.0]:
			var kk := float(k)
			var pos := Vector3(p.x, gy + 0.78, p.z) + off * 4.45 + tangent * (kk * 3.2)
			var sz := Vector3(1.9, 0.26, 0.55) if absf(kk) > 0.5 else Vector3(1.6, 0.26, 0.55)
			var yaw := atan2(off.x, off.z)
			_box("stone_dark", pos, sz, yaw)
	# front steps facing the start (+Z), each laid as three slabs with real joints
	for i in 3:
		var step_w := 4.2 + i * 0.5
		var top := gy + 1.05 - i * 0.3
		var zc := p.z + 5.0 + 0.32 + i * 0.42
		var step_xf := Transform3D(Basis.IDENTITY, Vector3(p.x, (top + gy - 0.5) * 0.5, zc))
		_slab_row_xf("stone", step_xf, Vector3(step_w, top - (gy - 0.5), 0.46), 3, SLAB_GAP)
	# simple collision: one box for the terrace, plus the steps
	_add_box_collider("PagodaBase", Vector3(p.x, gy + 0.3, p.z), Vector3(10.0, 2.1, 10.0))
	for i in 3:
		var top2 := gy + 1.05 - i * 0.3
		var zc2 := p.z + 5.0 + 0.32 + i * 0.42
		_add_box_collider("PagodaStep%d" % i, Vector3(p.x, (top2 + gy - 0.3) * 0.5, zc2), Vector3(4.2 + i * 0.5, top2 - (gy - 0.3), 0.46))

	var y := gy + 1.35
	# raised stone drum under the hall
	_box("stone", Vector3(p.x, y + 0.16, p.z), Vector3(6.4, 0.32, 6.4))
	_cyl("stone", Vector3(p.x, y + 0.32, p.z), Vector3(p.x, y + 0.42, p.z), 2.6, 2.45, 24, true)
	y += 0.42

	var tiers := [
		{"half": 2.9, "body": 4.0, "rb": 5.3, "rt": 2.7, "rh": 1.95, "up": 0.8, "door": true},
		{"half": 2.15, "body": 3.0, "rb": 4.0, "rt": 1.85, "rh": 1.65, "up": 0.65, "door": false},
		{"half": 1.5, "body": 2.6, "rb": 3.0, "rt": 0.6, "rh": 1.5, "up": 0.55, "door": false},
	]
	var tier_holder := Node3D.new()
	tier_holder.name = "Tiers"
	holder.add_child(tier_holder)
	for ti in tiers.size():
		var td: Dictionary = tiers[ti]
		var half: float = td["half"]
		var body: float = td["body"]
		if ti > 0:
			# gallery drum between roof and body
			_box("wood", Vector3(p.x, y + 0.14, p.z), Vector3(half * 2.35, 0.28, half * 2.35))
			_add_box_collider("PagodaTier%d" % ti, Vector3(p.x, y + 0.14, p.z), Vector3(half * 2.35, 0.28, half * 2.35))
			y += 0.28
		var marker := Node3D.new()
		marker.name = "Tier%d" % ti
		marker.position = Vector3(0.0, y - p.y, 0.0)
		tier_holder.add_child(marker)
		_draw_tier(p.x, y, p.z, half, body, td["rb"], td["rt"], td["rh"], td["up"], bool(td["door"]))
		y += body + float(td["rh"])

	# bronze finial spire
	_finial(p.x, y, p.z)
	_build_bell(p, gy)
	holder.set_meta("height", y - p.y + 3.45)
	# the whole upper tier gets a light collision box so the player cannot clip into the hall
	_add_box_collider("PagodaHall", Vector3(p.x, gy + 1.35 + 2.0, p.z), Vector3(5.8, 4.0, 5.8))

func _draw_tier(cx: float, y: float, cz: float, half: float, body: float, rb: float, rt: float, rh: float, up: float, door: bool) -> void:
	var mid := y + body * 0.5
	# wall core
	var core := half - 0.16
	_box("wood", Vector3(cx, mid, cz), Vector3(core * 2.0, body, core * 2.0))
	# corner and mid columns
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var cp := Vector3(cx + sx * (half - 0.12), y, cz + sz * (half - 0.12))
			_cyl("wood", cp, cp + Vector3(0, body + 0.08, 0), 0.24, 0.20, 10, true)
	for s in 4:
		var a := float(s) * PI * 0.5
		var off := Vector3(sin(a), 0.0, cos(a))
		var tangent := Vector3(cos(a), 0.0, -sin(a))
		var mp := Vector3(cx, y, cz) + off * (half - 0.12)
		_cyl("wood", mp, mp + Vector3(0, body + 0.05, 0), 0.18, 0.15, 8, true)
		# horizontal beams top and bottom
		var yaw := atan2(off.x, off.z)
		_box("wood", Vector3(cx, y + 0.18, cz) + off * (half - 0.04), Vector3(core * 2.0 + 0.15, 0.28, 0.24), yaw)
		_box("wood", Vector3(cx, y + body - 0.16, cz) + off * (half - 0.04), Vector3(core * 2.0 + 0.2, 0.32, 0.28), yaw)
		# windows: warm glow panels in dark frames
		if door and s == 0:
			_draw_panel(Vector3(cx, y + body * 0.45, cz) + off * (core + 0.03), tangent, off, 1.0, 2.05)
			for w in [-1.0, 1.0]:
				_draw_panel(Vector3(cx, y + body * 0.58, cz) + off * (core + 0.03) + tangent * (w * half * 0.66), tangent, off, 0.52, 1.3)
		else:
			for w in [-1.0, 1.0]:
				_draw_panel(Vector3(cx, y + body * 0.56, cz) + off * (core + 0.03) + tangent * (w * half * 0.5), tangent, off, 0.62, 1.4)
		# bracket sets (dougong) under the eave
		for k in [-0.68, 0.0, 0.68]:
			var kk := float(k)
			var bp := Vector3(cx, y + body - 0.02, cz) + off * (half + 0.10) + tangent * (kk * half)
			_box("wood", bp, Vector3(0.34, 0.22, 0.44), yaw)
			_box("wood", bp + off * 0.14 + Vector3(0, 0.18, 0), Vector3(0.52, 0.16, 0.36), yaw)
	# roof
	var xf := Transform3D(Basis.IDENTITY, Vector3(cx, y + body, cz))
	_roof("roof_tile", xf, rb, rb, rt, rt, rh, up, 8, 5, "roof_tile", "roof_tile")

func _draw_panel(center: Vector3, tangent: Vector3, off: Vector3, w: float, h: float) -> void:
	var yaw := atan2(off.x, off.z)
	_box("wood", center, Vector3(w + 0.18, h + 0.18, 0.07), yaw)
	_box("spirit_glow", center + off * 0.035, Vector3(w, h, 0.07), yaw)
	# a slim mullion cross so the glow reads as a lattice window
	_box("wood", center + off * 0.075, Vector3(0.06, h, 0.05), yaw)
	_box("wood", center + off * 0.075, Vector3(w, 0.06, 0.05), yaw)

func _finial(cx: float, y: float, cz: float) -> void:
	_cyl("bronze", Vector3(cx, y, cz), Vector3(cx, y + 0.28, cz), 0.62, 0.5, 16, true)
	var ring_y := [0.55, 0.95, 1.35, 1.75, 2.15]
	var radii := [0.44, 0.38, 0.32, 0.26, 0.2]
	for i in ring_y.size():
		var ry: float = y + ring_y[i]
		_cyl("bronze", Vector3(cx, ry, cz), Vector3(cx, ry + 0.14, cz), radii[i], radii[i] * 0.86, 14, true)
	_cyl("bronze", Vector3(cx, y + 0.2, cz), Vector3(cx, y + 2.95, cz), 0.12, 0.08, 8, false)
	_cyl("bronze", Vector3(cx, y + 2.9, cz), Vector3(cx, y + 3.45, cz), 0.16, 0.0, 10, false)

func _build_bell(p: Vector3, gy: float) -> void:
	# temple bell hanging under the front eave of the first tier, facing the approach
	var mouth := Vector3(p.x, gy + 4.60, p.z + 5.22)
	var xf := Transform3D(Basis.IDENTITY, mouth)
	# curved cast profile: open mouth, thick rounded lip, swelling shoulder, flat crown
	var profile: Array[Vector2] = [
		Vector2(0.0, 0.10), Vector2(0.30, 0.10), Vector2(0.355, 0.03), Vector2(0.38, 0.0),
		Vector2(0.405, 0.0), Vector2(0.425, 0.015),
		Vector2(0.418, 0.06), Vector2(0.398, 0.13), Vector2(0.372, 0.22), Vector2(0.342, 0.32),
		Vector2(0.312, 0.42), Vector2(0.285, 0.52), Vector2(0.262, 0.62), Vector2(0.242, 0.70),
		Vector2(0.224, 0.76), Vector2(0.20, 0.81), Vector2(0.165, 0.845), Vector2(0.10, 0.86),
		Vector2(0.05, 0.865), Vector2(0.0, 0.868),
	]
	_revolve("bronze", xf, profile, 40)
	# crown knob, hanging ring and the rod into the eave
	_revolve("bronze", xf, [
		Vector2(0.075, 0.858), Vector2(0.055, 0.885), Vector2(0.062, 0.905),
		Vector2(0.040, 0.925), Vector2(0.0, 0.93),
	], 16)
	var ring_xf := Transform3D(Basis(Vector3.RIGHT, PI * 0.5), mouth + Vector3(0.0, 1.00, 0.0))
	_torus("bronze", ring_xf, 0.055, 0.016, 16, 8)
	_cyl("bronze", mouth + Vector3(0.0, 1.055, 0.0), mouth + Vector3(0.0, 1.13, 0.0), 0.014, 0.012, 8, false)
	# cast relief band: raised collar ring with a row of twelve dome bosses below it
	_torus("bronze", Transform3D(Basis.IDENTITY, mouth + Vector3(0.0, 0.63, 0.0)), 0.268, 0.018, 36, 8)
	for k in 12:
		var a := TAU * float(k) / 12.0
		var d := Vector3(cos(a), 0.0, sin(a))
		var bxf := Transform3D(Basis(Quaternion(Vector3.UP, d)), mouth + d * 0.276 + Vector3(0.0, 0.55, 0.0))
		_dome("bronze", bxf, 0.036, 0.022, 10)
	bell_position = mouth + Vector3(0.0, 0.45, 0.0)
	var marker := Node3D.new()
	marker.name = "Bell"
	marker.position = bell_position
	marker.set_meta("mouth_y", mouth.y)
	add_child(marker)

# ---------------------------------------------------------------- gate

func _build_gate() -> void:
	_choose_gate()
	var xf := _gate_xf
	var holder := Node3D.new()
	holder.name = "Gate"
	holder.position = gate_position
	holder.rotation.y = xf.basis.get_euler().y
	holder.set_meta("clearance", 3.34)
	add_child(holder)

	# stone paving under the gate (visual only): three slabs with real joints over a dark bed
	_slab_row_xf("stone", xf * Transform3D(Basis.IDENTITY, Vector3(0, 0.03, 0)), Vector3(6.2, 0.1, 1.5), 3, SLAB_GAP)
	# pillars, footings and bronze collars
	for sx in [-1.0, 1.0]:
		var lx: float = sx * GATE_HALF
		var foot := xf * Transform3D(Basis.IDENTITY, Vector3(lx, 0.12, 0))
		_box_xf("stone_dark", foot, Vector3(1.25, 0.8, 1.25))
		_box_xf("stone", foot * Transform3D(Basis.IDENTITY, Vector3(0, 0.42, 0)), Vector3(1.0, 0.18, 1.0))
		var fw := xf * Vector3(lx, 0.0, 0.0)
		_moss_clumps(fw.x, fw.z, _ground(fw.x, fw.z), 0.8, 9, 0.18)
		var p0 := xf * Vector3(lx, 0.45, 0)
		var p1 := xf * Vector3(lx, 5.55, 0)
		_cyl("wood", p0, p1, 0.36, 0.29, 12, true)
		_cyl("bronze", xf * Vector3(lx, 0.62, 0), xf * Vector3(lx, 0.82, 0), 0.39, 0.38, 12, true)
		_cyl("bronze", xf * Vector3(lx, 5.35, 0), xf * Vector3(lx, 5.55, 0), 0.34, 0.32, 12, true)
		# small side stone lions/posts flanking each pillar
		var side := xf * Transform3D(Basis.IDENTITY, Vector3(lx + sx * 0.85, 0.3, 0))
		_box_xf("stone", side, Vector3(0.42, 1.0, 0.42))
		_box_xf("stone_dark", side * Transform3D(Basis.IDENTITY, Vector3(0, 0.62, 0)), Vector3(0.5, 0.14, 0.5))
		var sw := xf * Vector3(lx + sx * 0.85, 0.0, 0.0)
		_moss_clumps(sw.x, sw.z, _ground(sw.x, sw.z), 0.32, 4, 0.12)
	# collision: two pillars (with their footings)
	for i in 2:
		var lx: float = (-1.0 if i == 0 else 1.0) * GATE_HALF
		var c := xf * Vector3(lx, 2.45, 0)
		var basis := Basis(Vector3.UP, xf.basis.get_euler().y)
		_add_box_collider("GatePillar%d" % i, c, Vector3(GATE_PILLAR, 5.5, GATE_PILLAR), basis)
		var sc := xf * Vector3(lx + (-1.0 if i == 0 else 1.0) * 0.85, 0.5, 0)
		_add_box_collider("GatePost%d" % i, sc, Vector3(0.42, 1.0, 0.42), basis)

	# beams
	_box_xf("wood", xf * Transform3D(Basis.IDENTITY, Vector3(0, 3.55, 0)), Vector3(7.8, 0.42, 0.4))
	_box_xf("wood", xf * Transform3D(Basis.IDENTITY, Vector3(0, 5.1, 0)), Vector3(8.8, 0.46, 0.44))
	# upturned beam horns (bronze)
	for sx in [-1.0, 1.0]:
		var horn_basis := Basis(Vector3.BACK, sx * 0.55).rotated(Vector3.UP, xf.basis.get_euler().y)
		var hc := xf * Vector3(sx * 4.55, 5.25, 0)
		_add_box_xf("bronze", Transform3D(horn_basis, hc), Vector3(0.9, 0.22, 0.36))
		_cyl("bronze", xf * Vector3(sx * 4.35, 5.1, 0), xf * Vector3(sx * 4.55, 5.05, 0), 0.2, 0.16, 8, true)
	# side tie beams
	for sx in [-1.0, 1.0]:
		_box_xf("wood", xf * Transform3D(Basis.IDENTITY, Vector3(sx * 3.9, 4.25, 0)), Vector3(1.6, 0.28, 0.3))
		_add_box_xf("bronze", xf * Transform3D(Basis.IDENTITY, Vector3(sx * 4.72, 4.25, 0)), Vector3(0.16, 0.4, 0.4))

	# central plaque (no characters: a bronze medallion with a glowing spirit core)
	_box_xf("wood", xf * Transform3D(Basis.IDENTITY, Vector3(0, 4.35, 0)), Vector3(2.0, 1.05, 0.2))
	for sx in [-1.0, 1.0]:
		_box_xf("bronze", xf * Transform3D(Basis.IDENTITY, Vector3(sx * 1.02, 4.35, 0)), Vector3(0.1, 1.15, 0.24))
	for sy in [-1.0, 1.0]:
		_box_xf("bronze", xf * Transform3D(Basis.IDENTITY, Vector3(0, 4.35 + sy * 0.54, 0)), Vector3(2.14, 0.1, 0.24))
	for sz in [-1.0, 1.0]:
		var dc := xf * Vector3(0, 4.35, sz * 0.11)
		_cyl_n("bronze", dc, xf * Vector3(0, 4.35, sz * 0.17), 0.33, 0.33, 16)
		_cyl_n("spirit_glow", xf * Vector3(0, 4.35, sz * 0.17), xf * Vector3(0, 4.35, sz * 0.21), 0.21, 0.21, 14)

	# brackets under the roof
	for sx in [-2.4, -1.2, 0.0, 1.2, 2.4]:
		for sz in [-1.0, 1.0]:
			_box_xf("wood", xf * Transform3D(Basis.IDENTITY, Vector3(sx, 5.42, sz * 0.42)), Vector3(0.3, 0.22, 0.62))
			_box_xf("wood", xf * Transform3D(Basis.IDENTITY, Vector3(sx, 5.62, sz * 0.6)), Vector3(0.5, 0.16, 0.36))

	# tiled roof with 4 upturned corners
	var roof_xf := xf * Transform3D(Basis.IDENTITY, Vector3(0, 5.78, 0))
	_roof("roof_tile", roof_xf, 5.2, 1.95, 2.55, 0.16, 1.15, 0.55, 8, 4, "roof_tile", "roof_tile")
	# roof ridge beam + end ornaments
	_box_xf("bronze", roof_xf * Transform3D(Basis.IDENTITY, Vector3(0, 1.19, 0)), Vector3(5.35, 0.2, 0.22))
	for sx in [-1.0, 1.0]:
		var orn_basis := Basis(Vector3.BACK, sx * 0.5).rotated(Vector3.UP, xf.basis.get_euler().y)
		_cyl("bronze", roof_xf * Vector3(sx * 2.55, 1.22, 0), roof_xf * Vector3(sx * 2.95, 1.62, 0), 0.15, 0.03, 8, true)

	# hanging lanterns under the roof
	for sx in [-1.0, 1.0]:
		var lc := Vector3(sx * 2.2, 0.0, 0.0)
		_cyl("bronze", xf * (lc + Vector3(0, 5.2, 0)), xf * (lc + Vector3(0, 4.92, 0)), 0.04, 0.04, 6, false)
		_box_xf("wood", xf * Transform3D(Basis.IDENTITY, lc + Vector3(0, 4.84, 0)), Vector3(0.36, 0.1, 0.36))
		_box_xf("spirit_glow", xf * Transform3D(Basis.IDENTITY, lc + Vector3(0, 4.64, 0)), Vector3(0.28, 0.32, 0.28))
		_box_xf("wood", xf * Transform3D(Basis.IDENTITY, lc + Vector3(0, 4.45, 0)), Vector3(0.36, 0.1, 0.36))

# ---------------------------------------------------------------- lanterns

func _build_lanterns() -> void:
	halo_material = _make_halo_material()
	var holder := Node3D.new()
	holder.name = "Lanterns"
	add_child(holder)
	var placed := 0
	for slot in LANTERN_SLOTS:
		if placed >= 10:
			break
		var x: float = slot[0]
		var side: float = slot[1]
		var spot := Vector2.INF
		for dx in [0.0, 1.2, -1.2, 2.4, -2.4, 3.6, -3.6, 5.0, -5.0]:
			var p := _path_point(x + dx, side, Dressing.TRACK_HALF + 1.05)
			var opts := {"ignore_track": true, "start": 3.2}
			opts["extra_rects"] = [
				Rect2(pagoda_position.x - 6.5, pagoda_position.z - 6.5, 13.0, 13.0),
				Rect2(gate_position.x - 5.8, gate_position.z - 5.8, 11.6, 11.6),
			]
			var ok := _free_spot(p, 0.55, opts)
			if ok:
				for gp in _gate_pillars:
					if gp.distance_to(p) < 1.9:
						ok = false
						break
			if ok:
				spot = p
				break
		if spot == Vector2.INF:
			continue
		_place_lantern(holder, placed, spot)
		placed += 1
	lantern_count = placed

func _place_lantern(holder: Node3D, index: int, spot: Vector2) -> void:
	var gy := _ground(spot.x, spot.y)
	var bx := spot.x
	var bz := spot.y
	# weathered stone base, mossy foot and subtly tapered post
	_cyl("stone_dark", Vector3(bx, gy - 0.12, bz), Vector3(bx, gy + 0.16, bz), 0.4, 0.34, 10, true)
	_box("stone", Vector3(bx, gy + 0.16, bz), Vector3(0.62, 0.14, 0.62))
	_moss_clumps(bx, bz, gy, 0.42, 7, 0.13)
	_cyl("stone", Vector3(bx, gy + 0.22, bz), Vector3(bx, gy + 1.08, bz), 0.15, 0.115, 10, true)
	for m in 2:
		var ma := 0.8 + float(index) * 1.7 + float(m) * 2.6
		var my := gy + 0.4 + float(m) * 0.26
		_box("stone_moss", Vector3(bx + cos(ma) * 0.125, my, bz + sin(ma) * 0.125), Vector3(0.06, 0.28, 0.11), ma)
	# shelf
	_cyl("stone_dark", Vector3(bx, gy + 1.06, bz), Vector3(bx, gy + 1.16, bz), 0.34, 0.3, 10, true)
	_box("stone_dark", Vector3(bx, gy + 1.16, bz), Vector3(0.66, 0.1, 0.66))
	# glowing chamber with wooden corner posts
	var cy := gy + 1.42
	_box("spirit_glow", Vector3(bx, cy, bz), Vector3(0.34, 0.38, 0.34))
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_box("wood", Vector3(bx + sx * 0.2, cy, bz + sz * 0.2), Vector3(0.07, 0.46, 0.07))
	_box("wood", Vector3(bx, cy + 0.24, bz), Vector3(0.5, 0.08, 0.5))
	_box("wood", Vector3(bx, cy - 0.24, bz), Vector3(0.5, 0.08, 0.5))
	# little tiled cap and stone finial
	var xf := Transform3D(Basis.IDENTITY, Vector3(bx, gy + 1.56, bz))
	_roof("roof_tile", xf, 0.5, 0.5, 0.06, 0.06, 0.36, 0.12, 4, 2, "roof_tile", "roof_tile")
	_cyl("stone_dark", Vector3(bx, gy + 1.92, bz), Vector3(bx, gy + 2.08, bz), 0.08, 0.02, 8, true)

	# collision: thin cylinder around the post
	var cs := CollisionShape3D.new()
	cs.name = "Lantern%d" % index
	var shape := CylinderShape3D.new()
	shape.radius = 0.42
	shape.height = 2.0
	cs.shape = shape
	cs.position = Vector3(bx, gy + 0.95, bz)
	_collider_body.add_child(cs)

	# marker node + additive halo that brightens at night (no dynamic lights: cheap)
	var marker := Node3D.new()
	marker.name = "Lantern%d" % index
	marker.position = Vector3(bx, gy, bz)
	marker.set_meta("glow", true)
	holder.add_child(marker)
	var halo := MeshInstance3D.new()
	halo.name = "Halo"
	var quad := QuadMesh.new()
	quad.size = Vector2(1.9, 1.9)
	halo.mesh = quad
	halo.material_override = halo_material
	halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	halo.position = Vector3(0.0, cy - gy, 0.0)
	halo.visible = false
	marker.add_child(halo)
	_halos.append(halo)

# ---------------------------------------------------------------- dais and columns

func _build_dais_and_columns() -> void:
	var spot := Vector2.INF
	for c in DAIS_SLOTS:
		var p := Vector2(float(c[0]), float(c[1]))
		var opts := {"start": 6.0, "track_gap": 1.2}
		opts["extra_rects"] = [
			Rect2(pagoda_position.x - 6.5, pagoda_position.z - 6.5, 13.0, 13.0),
			Rect2(gate_position.x - 5.8, gate_position.z - 5.8, 11.6, 11.6),
		]
		if _free_spot(p, 3.3, opts):
			spot = p
			break
	if spot == Vector2.INF:
		spot = Vector2(16.0, 12.0)
	var gy := _ground(spot.x, spot.y)
	dais_position = Vector3(spot.x, gy, spot.y)
	var dais := Node3D.new()
	dais.name = "Dais"
	dais.position = dais_position
	add_child(dais)

	# three shallow slab steps: each disc is split into radial slabs with real gaps over a
	# recessed dark stone backing (like the paving), plus a recessed ring joint at each riser
	# base, mossy rim, bronze studs and a central censer
	var radii := [3.0, 2.4, 1.8]
	var layers := ["stone_dark", "stone", "stone"]
	var sectors := [10, 8, 6]
	var yaws := [0.0, 0.21, 0.11]
	for i in radii.size():
		var r: float = radii[i]
		var y0 := gy - 0.12 + float(i) * 0.16
		var top := y0 + 0.16
		var slab_y0 := y0
		if i > 0:
			var rd := r - JOINT_DEPTH
			_cyl("stone_dark", Vector3(spot.x, y0, spot.y), Vector3(spot.x, y0 + 0.028, spot.y), rd, rd, 28, false)
			slab_joints.append({
				"type": "ring",
				"center": Vector3(spot.x, y0 + 0.014, spot.y),
				"radius": r,
				"depth": JOINT_DEPTH,
				"sides": 28,
			})
			joint_count += 1
			slab_y0 = y0 + 0.028
		_slab_disc(String(layers[i]), spot, slab_y0, top - slab_y0, r, int(sectors[i]), SLAB_GAP, float(yaws[i]), i)
	_moss_clumps(spot.x, spot.y, gy, 3.04, 24, 0.22)
	_place_coins(spot, gy)
	# centre bronze disc with a beveled raised rim, then the censer
	_disc_rim(spot, gy)
	var cbase := gy + 0.36
	_cyl("stone_dark", Vector3(spot.x, cbase, spot.y), Vector3(spot.x, cbase + 0.1, spot.y), 0.5, 0.44, 12, true)
	_cyl("bronze", Vector3(spot.x, cbase + 0.1, spot.y), Vector3(spot.x, cbase + 0.46, spot.y), 0.3, 0.38, 14, true)
	for k in 3:
		var a := TAU * float(k) / 3.0
		var lp := Vector3(spot.x + cos(a) * 0.24, cbase + 0.02, spot.y + sin(a) * 0.24)
		_cyl("bronze", lp, lp + Vector3(0, 0.16, 0), 0.07, 0.05, 6, true)
	_cyl("spirit_glow", Vector3(spot.x, cbase + 0.46, spot.y), Vector3(spot.x, cbase + 0.50, spot.y), 0.26, 0.2, 14, true)

	# collision: low cylinder for the dais plus the censer
	var cs := CollisionShape3D.new()
	cs.name = "Dais"
	var shape := CylinderShape3D.new()
	shape.radius = 2.85
	shape.height = 0.58
	cs.shape = shape
	cs.position = Vector3(spot.x, gy + 0.05, spot.y)
	_collider_body.add_child(cs)
	var cs2 := CollisionShape3D.new()
	cs2.name = "Censer"
	var shape2 := CylinderShape3D.new()
	shape2.radius = 0.42
	shape2.height = 0.62
	cs2.shape = shape2
	cs2.position = Vector3(spot.x, cbase + 0.3, spot.y)
	_collider_body.add_child(cs2)

	# broken columns around the dais
	var cols := Node3D.new()
	cols.name = "Columns"
	add_child(cols)
	var angles := [0.35, 1.95, 3.35, 4.75, 5.75]
	var heights := [2.7, 1.15, 3.15, 0.85, 1.9]
	for i in angles.size():
		var placed := false
		for rad in [4.7, 5.5, 6.3]:
			var rr := float(rad)
			var a: float = angles[i]
			var p := spot + Vector2(cos(a), sin(a)) * rr
			var opts := {"start": 5.5, "track_gap": 1.0}
			opts["extra_rects"] = [
				Rect2(pagoda_position.x - 6.5, pagoda_position.z - 6.5, 13.0, 13.0),
				Rect2(gate_position.x - 5.8, gate_position.z - 5.8, 11.6, 11.6),
			]
			if not _free_spot(p, 0.65, opts):
				continue
			if p.distance_to(spot) < 3.6:
				continue
			var h: float = heights[i] * _rng.randf_range(0.85, 1.1)
			_place_column(cols, i, p, h)
			placed = true
			break
		if placed:
			column_count += 1

## Twelve offering coins around the censer plus a small leaning stack.
func _place_coins(spot: Vector2, gy: float) -> void:
	var top := gy + 0.36
	var radius := 0.09
	var thick := 0.024
	for k in 12:
		var a := TAU * float(k) / 12.0
		var pos := Vector3(spot.x + cos(a) * 1.32, top + thick * 0.5, spot.y + sin(a) * 1.32)
		var yaw := float(k) * 2.399
		var tilt := Basis(Vector3(cos(a), 0.0, sin(a)), sin(float(k) * 1.7) * 0.035)
		_coin(pos, radius, thick, Basis(Vector3.UP, yaw) * tilt)
	var sa := 2.2
	var sp := Vector3(spot.x + cos(sa) * 1.12, top, spot.y + sin(sa) * 1.12)
	for i in 3:
		var off := Vector3(sin(float(i) * 2.1) * 0.005, thick * (float(i) + 0.5), cos(float(i) * 1.3) * 0.005)
		_coin(sp + off, radius, thick, Basis(Vector3.UP, 0.6 + float(i) * 0.9))

func _coin(center: Vector3, radius: float, thick: float, basis: Basis) -> void:
	var r := radius
	var h := thick * 0.5
	var b := 0.006
	# beveled edge, raised rim, sunken field and a small cast centre boss
	var profile: Array[Vector2] = [
		Vector2(0.0, -h),
		Vector2(r - b, -h),
		Vector2(r, -h + b),
		Vector2(r, h - b),
		Vector2(r - b, h),
		Vector2(r * 0.68, h),
		Vector2(r * 0.68 - 0.008, h - 0.005),
		Vector2(r * 0.26, h - 0.005),
		Vector2(r * 0.20, h + 0.003),
		Vector2(0.0, h + 0.006),
	]
	_revolve("bronze", Transform3D(basis, center), profile, 24)

## Bronze disc inlaid in the dais top: 48-sided smooth lathe with a beveled raised rim.
## Uses its own "bronze_disc" material: dark aged bronze rim and studs, worn bevel edge,
## and dark verdigris only in patches in the recessed field (vertex colours read as
## albedo over a luminance-only grain).
func _disc_rim(spot: Vector2, gy: float) -> void:
	var y0 := gy + 0.345
	var xf := Transform3D(Basis.IDENTITY, Vector3(spot.x, y0, spot.y))
	var profile: Array[Vector2] = [
		Vector2(0.0, 0.0),
		Vector2(0.905, 0.0),
		Vector2(0.95, 0.013),
		Vector2(0.95, 0.024),
		Vector2(0.938, 0.036),
		Vector2(0.895, 0.038),
		Vector2(0.86, 0.038),
		Vector2(0.842, 0.030),
		Vector2(0.80, 0.030),
		Vector2(0.66, 0.030),
		Vector2(0.52, 0.030),
		Vector2(0.38, 0.030),
		Vector2(0.24, 0.030),
		Vector2(0.10, 0.030),
		Vector2(0.0, 0.030),
	]
	var rim_colors: Array[Color] = []
	for k in profile.size():
		if k == 3 or k == 4:
			rim_colors.append(BRONZE_DISC_WORN)
		else:
			rim_colors.append(BRONZE_DISC_RIM)
	_revolve("bronze_disc", xf, profile, 48, rim_colors)
	for k in 12:
		var a := TAU * (float(k) + 0.5) / 12.0
		var bp := Vector3(spot.x + cos(a) * 0.68, y0 + 0.030, spot.y + sin(a) * 0.68)
		_dome("bronze_disc", Transform3D(Basis.IDENTITY, bp), 0.022, 0.013, 8)

## Deterministic verdigris patch mask (0 bronze .. 1 verdigris) for a point in the disc's
## recessed field, in disc-local polar coordinates (radius, angle). Only patches get green;
## most of the field stays dark bronze.
static func _disc_patina(radius: float, angle: float) -> float:
	if radius > 0.80:
		return 0.0
	var px := cos(angle) * radius
	var pz := sin(angle) * radius
	var mask := 0.0
	for p in BRONZE_DISC_PATCHES:
		var a := deg_to_rad(float(p[0]))
		var cx := cos(a) * float(p[1])
		var cz := sin(a) * float(p[1])
		var d := Vector2(px - cx, pz - cz).length()
		d += 0.022 * sin(angle * 7.0 + float(p[0]) * 0.13) + 0.016 * cos(radius * 31.0 + float(p[0]))
		var t := clampf((float(p[2]) - d) / 0.05, 0.0, 1.0)
		mask = maxf(mask, t * t * (3.0 - 2.0 * t))
	return mask

## Final sRGB vertex colour for the disc at a local polar position, given its rim/recess
## base colour: verdigris replaces the bronze only where a patch mask reaches.
static func _disc_color(base: Color, radius: float, angle: float) -> Color:
	var m := _disc_patina(radius, angle)
	if m <= 0.0:
		return base
	return base.lerp(BRONZE_DISC_RECESS, m)

func _place_column(cols: Node3D, index: int, p: Vector2, h: float) -> void:
	var gy := _ground(p.x, p.y)
	var marker := Node3D.new()
	marker.name = "Column%d" % index
	marker.position = Vector3(p.x, gy, p.y)
	marker.set_meta("height", h)
	cols.add_child(marker)
	# square plinth with a mossy foot
	_box("stone_dark", Vector3(p.x, gy + 0.04, p.y), Vector3(0.95, 0.3, 0.95), _rng.randf_range(-0.12, 0.12))
	_moss_clumps(p.x, p.y, gy, 0.58, 6, 0.15)
	# shaft built as stacked drums with chipped edges at the recessed dark joints; one or two
	# drums are turned and shifted a few cm and the last drum ends in a broken irregular top
	var lean_a := _rng.randf() * TAU
	var lean := _rng.randf_range(0.0, 0.08)
	var dir := Vector3(cos(lean_a), 0.0, sin(lean_a))
	var base := Vector3(p.x, gy + 0.16, p.y)
	var top := base + Vector3.UP * cos(lean) * h + dir * sin(lean) * h
	var r0 := 0.34
	var r1 := 0.29
	var axis_v := top - base
	var length := axis_v.length()
	var axis_d := axis_v / maxf(length, 0.0001)
	var n_drums := maxi(1, int(round(length / 0.62)))
	var marker_pos := Vector3(p.x, gy, p.y)
	var shifts: Array[Vector3] = []
	var yaws_d: Array[float] = []
	var shift_first := _rng.randi_range(0, n_drums - 1)
	var shift_second := -1
	if n_drums > 1 and _rng.randf() < 0.5:
		shift_second = (shift_first + 1) % n_drums
	for i in n_drums:
		yaws_d.append(_rng.randf_range(0.18, TAU - 0.18))
		if i == shift_first or i == shift_second:
			var sa := _rng.randf() * TAU
			shifts.append(Vector3(cos(sa), 0.0, sin(sa)) * _rng.randf_range(0.012, 0.022))
		else:
			shifts.append(Vector3.ZERO)
	var joints: Array[Vector3] = []
	var drums_meta: Array[Dictionary] = []
	for i in n_drums:
		var ta := length * float(i) / float(n_drums)
		var tb := length * float(i + 1) / float(n_drums)
		var is_last := i == n_drums - 1
		var end_a := ta if i == 0 else ta + JOINT_HALF
		var end_b := tb if is_last else tb - JOINT_HALF
		var sh := shifts[i]
		var pa := base + axis_v * (end_a / length) + sh
		var pb := base + axis_v * (end_b / length) + sh
		var ra := lerpf(r0, r1, end_a / length)
		var rb := lerpf(r0, r1, end_b / length)
		_drum("stone", pa, pb, ra, rb, 14, yaws_d[i], i > 0, not is_last, true, not is_last)
		drums_meta.append({
			"index": i,
			"center": base + axis_v * ((ta + tb) * 0.5 / length) + sh - marker_pos,
			"yaw": yaws_d[i],
			"shift": sh,
			"radius": (ra + rb) * 0.5,
		})
		if not is_last:
			var rj := lerpf(r0, r1, tb / length)
			var mean_sh := (sh + shifts[i + 1]) * 0.5
			var ga := base + axis_v * ((tb - JOINT_HALF) / length) + mean_sh
			var gb := base + axis_v * ((tb + JOINT_HALF) / length) + mean_sh
			_cyl("stone_dark", ga, gb, rj - JOINT_DEPTH, rj - JOINT_DEPTH, 14, false)
			joints.append(base + axis_v * (tb / length) + mean_sh - marker_pos)
			joint_count += 1
	marker.set_meta("joints", joints)
	marker.set_meta("drums", drums_meta)
	# carved band rings between the drum joints
	for frac in [0.10, 0.90]:
		var f := float(frac)
		var c: Vector3 = base.lerp(top, f)
		var axis := (top - base).normalized()
		var rb0 := lerpf(r0, r1, f)
		_cyl("stone_dark", c, c + axis * 0.12, rb0 + 0.035, rb0 + 0.02, 14, true)
	# jagged broken irregular top on the last drum (tilted, chipped fracture, not a flat cut)
	var top_center := base + axis_v + shifts[n_drums - 1]
	_broken_top("stone", top_center, axis_d, r1, 14, lean_a + yaws_d[n_drums - 1])
	# fallen drums on the ground, each two half-drums meeting at a chipped recessed dark groove
	for k in 2:
		var da := _rng.randf() * TAU
		var dp := Vector2(p.x, p.y) + Vector2(cos(da), sin(da)) * _rng.randf_range(0.95, 1.35)
		var dg := _ground(dp.x, dp.y)
		var ax := Vector3(cos(da + 1.4), _rng.randf_range(-0.1, 0.1), sin(da + 1.4)).normalized()
		var mid := Vector3(dp.x, dg + 0.28, dp.y)
		var fyaw0 := _rng.randf() * TAU
		var fyaw1 := _rng.randf() * TAU
		_drum("stone", mid - ax * 0.337, mid - ax * JOINT_HALF, 0.325, 0.32, 12, fyaw0, false, true, true, true)
		_drum("stone", mid + ax * JOINT_HALF, mid + ax * 0.337, 0.32, 0.315, 12, fyaw1, true, false, true, true)
		_cyl("stone_dark", mid - ax * JOINT_HALF, mid + ax * JOINT_HALF, 0.32 - JOINT_DEPTH, 0.32 - JOINT_DEPTH, 12, false)
		joint_count += 1
		_moss_clumps(dp.x, dp.y, dg, 0.4, 3, 0.11)
	# simple collision: upright cylinder for the standing shaft
	var cs := CollisionShape3D.new()
	cs.name = "Column%d" % index
	var shape := CylinderShape3D.new()
	shape.radius = 0.44
	shape.height = maxf(0.5, h)
	cs.shape = shape
	cs.position = Vector3(p.x, gy + 0.2 + h * 0.5, p.y)
	_collider_body.add_child(cs)

## Deterministic low clumps of mossy stone around a foot or rim (visual only).
func _moss_clumps(cx: float, cz: float, gy: float, radius: float, count: int, size := 0.16, base_y := 0.0) -> void:
	for i in count:
		var a := TAU * float(i) / float(count) + 0.37
		var r := radius * (0.92 + 0.14 * absf(sin(a * 2.3 + cx * 0.7 + cz * 0.3)))
		var h := size * (0.7 + 0.8 * absf(sin(a * 3.1 + cz * 0.5 + cx * 0.2)))
		var px := cx + cos(a) * r
		var pz := cz + sin(a) * r
		_box("stone_moss", Vector3(px, gy + base_y + h * 0.5 - 0.02, pz), Vector3(size * 1.5, h, size), a + 0.4)

func _make_halo_material() -> StandardMaterial3D:
	if _halo_tex == null:
		var size := 64
		var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
		for y in size:
			for x in size:
				var d := Vector2(float(x) - (size - 1) * 0.5, float(y) - (size - 1) * 0.5).length() / (size * 0.5)
				var core := clampf(1.0 - d, 0.0, 1.0)
				var a := pow(core, 2.6)
				img.set_pixel(x, y, Color(1.0, 0.72, 0.42, a))
		_halo_tex = ImageTexture.create_from_image(img)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.billboard_keep_scale = true
	mat.albedo_texture = _halo_tex
	mat.albedo_color = Color(HALO_COLOR.r, HALO_COLOR.g, HALO_COLOR.b, DAY_HALO)
	mat.disable_receive_shadows = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.no_depth_test = false
	return mat

# ---------------------------------------------------------------- night glow

func _process(delta: float) -> void:
	if halo_material == null:
		return
	_clock += delta
	var night := 0.0
	var p := get_parent()
	if p:
		var dn := p.get_node_or_null("DayNight")
		if dn and dn.has_method("_night_factor"):
			night = clampf(float(dn.call("_night_factor")), 0.0, 1.0)
		elif dn and dn.has_method("light_level"):
			night = 1.0 - clampf(float(dn.call("light_level")), 0.0, 1.0)
	if absf(night - _night) > 0.01:
		_night = night
		var on := _night > 0.05
		for h in _halos:
			h.visible = on
	var flicker := 1.0 + 0.07 * sin(_clock * 6.3) * _night
	var a := clampf(lerpf(DAY_HALO, NIGHT_HALO, _night) * flicker, 0.0, 1.0)
	halo_material.albedo_color = Color(HALO_COLOR.r, HALO_COLOR.g, HALO_COLOR.b, a)

# ---------------------------------------------------------------- geometry kit

func _st(kind: String) -> SurfaceTool:
	if not _tools.has(kind):
		var s := SurfaceTool.new()
		s.begin(Mesh.PRIMITIVE_TRIANGLES)
		if kind == "bronze_disc":
			s.set_color(BRONZE_DISC_RIM)
		_tools[kind] = s
	return _tools[kind]

func _tri_n(kind: String, a: Vector3, b: Vector3, c: Vector3, n: Vector3) -> void:
	var face := (c - a).cross(b - a)
	if face.dot(n) < 0.0:
		var t := b
		b = c
		c = t
	var st := _st(kind)
	st.set_normal(n)
	st.add_vertex(a)
	st.set_normal(n)
	st.add_vertex(b)
	st.set_normal(n)
	st.add_vertex(c)

func _smooth_tri(kind: String, a: Vector3, na: Vector3, b: Vector3, nb: Vector3, c: Vector3, nc: Vector3, hint: Vector3, ca := Color(-1, 0, 0, -1), cb := Color(-1, 0, 0, -1), cc := Color(-1, 0, 0, -1)) -> void:
	var face := (c - a).cross(b - a)
	if face.dot(hint) < 0.0:
		var tp := b
		b = c
		c = tp
		var tn := nb
		nb = nc
		nc = tn
		var tc := cb
		cb = cc
		cc = tc
	var st := _st(kind)
	st.set_normal(na)
	if ca.r >= 0.0:
		st.set_color(ca)
	st.add_vertex(a)
	st.set_normal(nb)
	if cb.r >= 0.0:
		st.set_color(cb)
	st.add_vertex(b)
	st.set_normal(nc)
	if cc.r >= 0.0:
		st.set_color(cc)
	st.add_vertex(c)

func _quad(kind: String, a: Vector3, b: Vector3, c: Vector3, d: Vector3, hint: Vector3) -> void:
	var n := (c - a).cross(b - a)
	if n.dot(hint) < 0.0:
		n = -n
	if n.length_squared() < 1e-12:
		return
	n = n.normalized()
	_tri_n(kind, a, b, c, n)
	_tri_n(kind, a, c, d, n)

## A row of stone slabs along the local X axis: real gaps between the slabs reveal a recessed
## dark stone backing, so the joints are geometry (not a texture line). Records every seam in
## slab_joints for the test.
func _slab_row_xf(kind: String, xf: Transform3D, size: Vector3, slabs: int, gap: float) -> void:
	var count := maxi(2, slabs)
	var slab_w := (size.x - gap * float(count - 1)) / float(count)
	var backing_h := maxf(0.02, size.y - 0.04)
	for i in count:
		var x := -size.x * 0.5 + slab_w * 0.5 + float(i) * (slab_w + gap)
		var cx := xf.origin + xf.basis * Vector3(x, 0.0, 0.0)
		_box_xf(kind, Transform3D(xf.basis, cx), Vector3(slab_w, size.y, size.z))
	for i in count - 1:
		var sx := -size.x * 0.5 + float(i + 1) * slab_w + gap * (float(i) + 0.5)
		# recessed dark stone strip filling the joint 4 cm below the slab tops
		var strip_center := xf.origin + xf.basis * Vector3(sx, -0.02, 0.0)
		_box_xf("stone_dark", Transform3D(xf.basis, strip_center), Vector3(gap * 2.2, backing_h, size.z - 0.04))
		var seam_center := xf.origin + xf.basis * Vector3(sx, size.y * 0.4, 0.0)
		var seam_axis := (xf.basis * Vector3(0.0, 0.0, 1.0)).normalized()
		slab_joints.append({
			"type": "slab",
			"center": seam_center,
			"axis": seam_axis,
			"half_len": size.z * 0.5,
			"gap": gap,
			"top": (xf * Vector3(sx, size.y * 0.5, 0.0)).y,
		})
		joint_count += 1

func _box(kind: String, center: Vector3, size: Vector3, yaw := 0.0) -> void:
	var xf := Transform3D(Basis(Vector3.UP, yaw), center)
	_box_xf(kind, xf, size)

func _box_xf(kind: String, xf: Transform3D, size: Vector3) -> void:
	var h := size * 0.5
	var b := xf.basis
	var o := xf.origin
	var faces := [
		[[Vector3(h.x, -h.y, -h.z), Vector3(h.x, h.y, -h.z), Vector3(h.x, h.y, h.z), Vector3(h.x, -h.y, h.z)], Vector3(1, 0, 0)],
		[[Vector3(-h.x, -h.y, h.z), Vector3(-h.x, h.y, h.z), Vector3(-h.x, h.y, -h.z), Vector3(-h.x, -h.y, -h.z)], Vector3(-1, 0, 0)],
		[[Vector3(-h.x, h.y, -h.z), Vector3(h.x, h.y, -h.z), Vector3(h.x, h.y, h.z), Vector3(-h.x, h.y, h.z)], Vector3(0, 1, 0)],
		[[Vector3(-h.x, -h.y, h.z), Vector3(h.x, -h.y, h.z), Vector3(h.x, -h.y, -h.z), Vector3(-h.x, -h.y, -h.z)], Vector3(0, -1, 0)],
		[[Vector3(-h.x, -h.y, h.z), Vector3(h.x, -h.y, h.z), Vector3(h.x, h.y, h.z), Vector3(-h.x, h.y, h.z)], Vector3(0, 0, 1)],
		[[Vector3(h.x, -h.y, -h.z), Vector3(-h.x, -h.y, -h.z), Vector3(-h.x, h.y, -h.z), Vector3(h.x, h.y, -h.z)], Vector3(0, 0, -1)],
	]
	for f in faces:
		var pts: Array = f[0]
		var hint: Vector3 = b * (f[1] as Vector3)
		_quad(kind, o + b * (pts[0] as Vector3), o + b * (pts[1] as Vector3), o + b * (pts[2] as Vector3), o + b * (pts[3] as Vector3), hint)

func _add_box_xf(kind: String, xf: Transform3D, size: Vector3) -> void:
	_box_xf(kind, xf, size)

func _cyl_n(kind: String, p0: Vector3, p1: Vector3, r0: float, r1: float, sides := 10) -> void:
	_cyl(kind, p0, p1, r0, r1, sides, true)

func _cyl(kind: String, p0: Vector3, p1: Vector3, r0: float, r1: float, sides := 10, caps := true) -> void:
	var axis := p1 - p0
	var length := axis.length()
	if length < 0.0001:
		return
	var d := axis / length
	var helper := Vector3.UP if absf(d.y) < 0.9 else Vector3.RIGHT
	var u := d.cross(helper).normalized()
	var v := d.cross(u).normalized()
	var ring0: Array[Vector3] = []
	var ring1: Array[Vector3] = []
	var nrms: Array[Vector3] = []
	for i in sides:
		var a := TAU * float(i) / float(sides)
		var dir := u * cos(a) + v * sin(a)
		ring0.append(p0 + dir * r0)
		ring1.append(p1 + dir * r1)
		nrms.append(dir)
	for i in sides:
		var j := (i + 1) % sides
		var hint := (nrms[i] + nrms[j]).normalized()
		_smooth_tri(kind, ring0[i], nrms[i], ring0[j], nrms[j], ring1[j], nrms[j], hint)
		_smooth_tri(kind, ring0[i], nrms[i], ring1[j], nrms[j], ring1[i], nrms[i], hint)
	if caps:
		if r0 > 0.001:
			for i in sides:
				var j := (i + 1) % sides
				_tri_n(kind, p0, ring0[i], ring0[j], -d)
		if r1 > 0.001:
			for i in sides:
				var j := (i + 1) % sides
				_tri_n(kind, p1, ring1[i], ring1[j], d)

## Depth of the chipped rim at angle a around a drum edge: a few deterministic wedge chips
## (3-16 mm deep) keyed to the drum's yaw so a turned drum shows a different chipped pattern.
func _chip_profile(angle: float, yaw: float) -> float:
	var depth := 0.003
	var chips := [
		[0.0, 0.013, 0.34],
		[2.15, 0.011, 0.27],
		[4.05, 0.009, 0.23],
		[5.3, 0.007, 0.20],
	]
	for c in chips:
		var d := wrapf(angle + yaw - float(c[0]), -PI, PI)
		var w := float(c[2])
		depth += float(c[1]) * exp(-(d * d) / (w * w))
	return minf(depth, 0.016)

## A drum of the shaft (or a fallen half-drum): a tapered cylinder with a chamfered, chipped
## rim at each end that meets a joint. Chips are geometry (radial variation around the rim),
## so the joints read as chipped edges rather than clean machined cuts.
func _drum(kind: String, p0: Vector3, p1: Vector3, r0: float, r1: float, sides: int, yaw: float, chip_lo: bool, chip_hi: bool, cap_lo: bool, cap_hi: bool) -> void:
	var axis := p1 - p0
	var length := axis.length()
	if length < 0.0001:
		return
	var d := axis / length
	var helper := Vector3.UP if absf(d.y) < 0.9 else Vector3.RIGHT
	var u := d.cross(helper).normalized()
	var v := d.cross(u).normalized()
	var cham := minf(0.028, length * 0.15)
	var ts: Array[float] = [0.0, cham, length - cham, length]
	var rings: Array = []
	for li in 4:
		var t: float = ts[li]
		var rr := lerpf(r0, r1, t / length)
		var ring: Array[Vector3] = []
		for i in sides:
			var a := TAU * float(i) / float(sides)
			var dirv := u * cos(a) + v * sin(a)
			var rad := rr
			if li == 0 and chip_lo:
				rad -= _chip_profile(a, yaw)
			elif li == 3 and chip_hi:
				rad -= _chip_profile(a, yaw)
			ring.append(p0 + d * t + dirv * rad)
		rings.append(ring)
	for li in 3:
		var pr: Array = rings[li]
		var qr: Array = rings[li + 1]
		for i in sides:
			var j := (i + 1) % sides
			var a0 := TAU * float(i) / float(sides)
			var a1 := TAU * float(j) / float(sides)
			var n0 := u * cos(a0) + v * sin(a0)
			var n1 := u * cos(a1) + v * sin(a1)
			var n0p: Vector3 = n0
			var n1p: Vector3 = n1
			if li == 0 or li == 2:
				var tilt := 0.55 if li == 0 else -0.55
				n0p = (n0 + d * tilt).normalized()
				n1p = (n1 + d * tilt).normalized()
			var hint := (n0 + n1).normalized()
			_smooth_tri(kind, pr[i], n0p, pr[j], n1p, qr[j], n1, hint)
			_smooth_tri(kind, pr[i], n0p, qr[j], n1, qr[i], n0, hint)
	if cap_lo and r0 > 0.001:
		var ring0: Array = rings[0]
		for i in sides:
			var j := (i + 1) % sides
			_tri_n(kind, p0, ring0[i], ring0[j], -d)
	if cap_hi and r1 > 0.001:
		var ring3: Array = rings[3]
		for i in sides:
			var j := (i + 1) % sides
			_tri_n(kind, p1, ring3[i], ring3[j], d)

## Broken irregular top of a snapped column: a tilted jagged fracture (heights vary around
## the rim, with one sharp notch) closed by rough facets, never a flat chopped cap.
func _broken_top(kind: String, center: Vector3, axis: Vector3, radius: float, sides: int, seed_angle: float) -> void:
	var d := axis.normalized()
	var helper := Vector3.UP if absf(d.y) < 0.9 else Vector3.RIGHT
	var u := d.cross(helper).normalized()
	var v := d.cross(u).normalized()
	var base_pts: Array[Vector3] = []
	var rim: Array[Vector3] = []
	var rim_n: Array[Vector3] = []
	var heights: Array[float] = []
	var fracture := seed_angle + 0.9
	for i in sides:
		var a := TAU * float(i) / float(sides)
		var dirv := u * cos(a) + v * sin(a)
		var jag := 0.5 + 0.5 * sin(a * 3.0 + seed_angle * 2.3)
		var jag2 := 0.5 + 0.5 * sin(a * 7.0 - seed_angle * 1.7)
		var slope := 0.5 + 0.5 * cos(a - fracture)
		var hh := 0.015 + 0.05 * jag + 0.03 * jag2 + 0.15 * slope * slope
		var nd := absf(wrapf(a - fracture - 1.1, -PI, PI))
		if nd < 0.6:
			hh -= 0.07 * (1.0 - nd / 0.6)
		hh = maxf(0.0, hh)
		heights.append(hh)
		var rad := radius * (0.95 + 0.04 * jag2)
		base_pts.append(center + dirv * rad)
		rim.append(center + dirv * rad + d * hh)
		rim_n.append((dirv + d * 0.25).normalized())
	for i in sides:
		var j := (i + 1) % sides
		var hint := (rim_n[i] + rim_n[j]).normalized()
		_smooth_tri(kind, base_pts[i], rim_n[i], base_pts[j], rim_n[j], rim[j], rim_n[j], hint)
		_smooth_tri(kind, base_pts[i], rim_n[i], rim[j], rim_n[j], rim[i], rim_n[i], hint)
	var max_h := 0.0
	for hh in heights:
		max_h = maxf(max_h, hh)
	var peak := center + d * (max_h * 0.8)
	for i in sides:
		var j := (i + 1) % sides
		_tri_n(kind, peak, rim[i], rim[j], d)

## One dais step as radial slabs: a recessed dark backing disc under stone wedge slabs with
## real angular gaps between them (same construction as the paving), recorded in slab_joints
## as "radial" entries.
func _slab_disc(kind: String, spot: Vector2, y0: float, height: float, radius: float, sectors: int, gap: float, yaw_offset: float, layer: int) -> void:
	var yt := y0 + height
	var backing_top := yt - 0.03
	_cyl("stone_dark", Vector3(spot.x, y0, spot.y), Vector3(spot.x, backing_top, spot.y), radius - 0.004, radius - 0.004, 28, true)
	var gap_ang := clampf(gap / maxf(radius, 0.3), 0.004, 0.12)
	var sector := TAU / float(sectors)
	var step := TAU / 48.0
	var center_b := Vector3(spot.x, y0, spot.y)
	var center_t := Vector3(spot.x, yt, spot.y)
	for k in sectors:
		var a0 := yaw_offset + float(k) * sector + gap_ang * 0.5
		var a1 := yaw_offset + float(k + 1) * sector - gap_ang * 0.5
		var m := maxi(2, int(ceil((a1 - a0) / step)))
		var top_pts: Array[Vector3] = []
		var bot_pts: Array[Vector3] = []
		for q in m + 1:
			var a := lerpf(a0, a1, float(q) / float(m))
			var dirv := Vector3(cos(a), 0.0, sin(a))
			top_pts.append(center_t + dirv * radius)
			bot_pts.append(center_b + dirv * radius)
		for q in m:
			_tri_n(kind, center_t, top_pts[q], top_pts[q + 1], Vector3.UP)
			var am := lerpf(a0, a1, (float(q) + 0.5) / float(m))
			var nrm := Vector3(cos(am), 0.0, sin(am))
			_quad(kind, bot_pts[q], bot_pts[q + 1], top_pts[q + 1], top_pts[q], nrm)
		var tangent0 := Vector3(-sin(a0), 0.0, cos(a0))
		_quad(kind, center_b, bot_pts[0], top_pts[0], center_t, -tangent0)
		var tangent1 := Vector3(-sin(a1), 0.0, cos(a1))
		_quad(kind, center_b, bot_pts[m], top_pts[m], center_t, tangent1)
		var gap_a := fposmod(yaw_offset + float(k + 1) * sector, TAU)
		slab_joints.append({
			"type": "radial",
			"center": Vector3(spot.x, backing_top, spot.y),
			"angle": gap_a,
			"radius": radius,
			"gap": gap,
			"gap_ang": gap_ang,
			"top": yt,
			"backing": backing_top,
			"layer": layer,
			"sectors": sectors,
		})
		joint_count += 1

## Smooth lathe surface around local +Y. profile is Vector2(radius, height) running around
## the outside from bottom to top; points on the axis close the shape.
func _revolve(kind: String, xf: Transform3D, profile: Array[Vector2], sides: int, colors: Array = []) -> void:
	var n := profile.size()
	if n < 2 or sides < 3:
		return
	var has_colors := colors.size() >= n
	var ns: Array[Vector2] = []
	for k in n:
		var t_prev := profile[k] - profile[k - 1] if k > 0 else Vector2.ZERO
		var t_next := profile[k + 1] - profile[k] if k < n - 1 else Vector2.ZERO
		var n_prev := Vector2(t_prev.y, -t_prev.x).normalized() if t_prev.length_squared() > 1e-12 else Vector2.ZERO
		var n_next := Vector2(t_next.y, -t_next.x).normalized() if t_next.length_squared() > 1e-12 else Vector2.ZERO
		var nr := n_prev + n_next
		if nr.length_squared() < 1e-8:
			nr = n_next if n_next != Vector2.ZERO else n_prev
		ns.append(nr.normalized())
	var b := xf.basis
	var o := xf.origin
	var up := Vector3.UP
	for i in sides:
		var a0 := TAU * float(i) / float(sides)
		var a1 := TAU * float(i + 1) / float(sides)
		var d0 := Vector3(cos(a0), 0.0, sin(a0))
		var d1 := Vector3(cos(a1), 0.0, sin(a1))
		for k in n - 1:
			var pr0 := profile[k]
			var pr1 := profile[k + 1]
			if pr0.x < 1e-6 and pr1.x < 1e-6:
				continue
			var n0 := b * (d0 * ns[k].x + up * ns[k].y)
			var n1 := b * (d1 * ns[k].x + up * ns[k].y)
			var n2 := b * (d1 * ns[k + 1].x + up * ns[k + 1].y)
			var n3 := b * (d0 * ns[k + 1].x + up * ns[k + 1].y)
			var p0 := o + b * (d0 * pr0.x + up * pr0.y)
			var p1 := o + b * (d1 * pr0.x + up * pr0.y)
			var p2 := o + b * (d1 * pr1.x + up * pr1.y)
			var p3 := o + b * (d0 * pr1.x + up * pr1.y)
			var hint := n0 + n1 + n2 + n3
			if hint.length_squared() < 1e-10:
				hint = b * up
			if has_colors:
				var c0: Color = colors[k]
				var c1: Color = colors[k + 1]
				if kind == "bronze_disc":
					var c00 := _disc_color(c0, pr0.x, a0)
					var c10 := _disc_color(c0, pr0.x, a1)
					var c11 := _disc_color(c1, pr1.x, a1)
					var c01 := _disc_color(c1, pr1.x, a0)
					_smooth_tri(kind, p0, n0, p1, n1, p2, n2, hint, c00, c10, c11)
					if pr0.x >= 1e-6 and pr1.x >= 1e-6:
						_smooth_tri(kind, p0, n0, p2, n2, p3, n3, hint, c00, c11, c01)
				else:
					_smooth_tri(kind, p0, n0, p1, n1, p2, n2, hint, c0, c0, c1)
					if pr0.x >= 1e-6 and pr1.x >= 1e-6:
						_smooth_tri(kind, p0, n0, p2, n2, p3, n3, hint, c0, c1, c1)
			else:
				_smooth_tri(kind, p0, n0, p1, n1, p2, n2, hint)
				if pr0.x >= 1e-6 and pr1.x >= 1e-6:
					_smooth_tri(kind, p0, n0, p2, n2, p3, n3, hint)

## Smooth torus around local +Y (ring lies in the local XZ plane).
func _torus(kind: String, xf: Transform3D, major_r: float, minor_r: float, major_segs: int, minor_segs: int) -> void:
	var b := xf.basis
	var o := xf.origin
	var up := Vector3.UP
	for i in major_segs:
		var a0 := TAU * float(i) / float(major_segs)
		var a1 := TAU * float(i + 1) / float(major_segs)
		var r0 := Vector3(cos(a0), 0.0, sin(a0))
		var r1 := Vector3(cos(a1), 0.0, sin(a1))
		var c0 := r0 * major_r
		var c1 := r1 * major_r
		for j in minor_segs:
			var b0 := TAU * float(j) / float(minor_segs)
			var b1 := TAU * float(j + 1) / float(minor_segs)
			var n00 := r0 * cos(b0) + up * sin(b0)
			var n01 := r0 * cos(b1) + up * sin(b1)
			var n10 := r1 * cos(b0) + up * sin(b0)
			var n11 := r1 * cos(b1) + up * sin(b1)
			var hint := b * (n00 + n01 + n10 + n11)
			_smooth_tri(kind, o + b * (c0 + n00 * minor_r), b * n00, o + b * (c1 + n10 * minor_r), b * n10, o + b * (c1 + n11 * minor_r), b * n11, hint)
			_smooth_tri(kind, o + b * (c0 + n00 * minor_r), b * n00, o + b * (c1 + n11 * minor_r), b * n11, o + b * (c0 + n01 * minor_r), b * n01, hint)

## Rounded cast boss (open base, local +Y points out of the surface).
func _dome(kind: String, xf: Transform3D, radius: float, height: float, sides: int) -> void:
	if kind == "bronze_disc":
		_st(kind).set_color(BRONZE_DISC_RIM)
	var profile: Array[Vector2] = [
		Vector2(radius, 0.0), Vector2(radius * 0.86, height * 0.5),
		Vector2(radius * 0.5, height * 0.86), Vector2(0.0, height),
	]
	_revolve(kind, xf, profile, sides)

## Curved East Asian hip roof with upturned corners, eave fascia, soffit and hip ridges.
func _roof(kind: String, xf: Transform3D, bx: float, bz: float, tx: float, tz: float, h: float, upturn: float, su := 8, sv := 5, hip_kind := "roof_tile", horn_kind := "roof_tile") -> void:
	var basis := xf.basis
	var tangent_axes := [Vector3(1, 0, 0), Vector3(0, 0, -1), Vector3(-1, 0, 0), Vector3(0, 0, 1)]
	var outward_axes := [Vector3(0, 0, 1), Vector3(1, 0, 0), Vector3(0, 0, -1), Vector3(-1, 0, 0)]
	for s in 4:
		var T: Vector3 = tangent_axes[s]
		var O: Vector3 = outward_axes[s]
		var tb := bx if absf(T.x) > 0.5 else bz
		var tt := tx if absf(T.x) > 0.5 else tz
		var ob := bz if absf(O.z) > 0.5 else bx
		var ot := tz if absf(O.z) > 0.5 else tx
		var grid: Array = []
		for j in sv + 1:
			var vv := float(j) / float(sv)
			var th := lerpf(tb, tt, vv)
			var oh := lerpf(ob, ot, vv)
			var row: Array = []
			for i in su + 1:
				var uu := -1.0 + 2.0 * float(i) / float(su)
				var flare := 1.0 + 0.06 * pow(absf(uu), 3.0) * (1.0 - vv)
				var yy := h * pow(vv, 1.35) + upturn * pow(absf(uu), 3.0) * pow(1.0 - vv, 2.0)
				var p := T * (uu * th * flare) + O * (oh * flare) + Vector3(0, yy, 0)
				row.append([p, Vector3.ZERO])
			grid.append(row)
		# smooth vertex normals from grid neighbours
		for j in sv + 1:
			for i in su + 1:
				var p: Vector3 = grid[j][i][0]
				var pm: Vector3 = grid[j][maxi(i - 1, 0)][0]
				var pp: Vector3 = grid[j][mini(i + 1, su)][0]
				var qm: Vector3 = grid[maxi(j - 1, 0)][i][0]
				var qp: Vector3 = grid[mini(j + 1, sv)][i][0]
				var du := pp - pm
				var dv := qp - qm
				var n := dv.cross(du)
				var hint := O + Vector3(0, 0.35, 0)
				if n.dot(hint) < 0.0:
					n = -n
				if n.length_squared() < 1e-12:
					n = hint
				grid[j][i][1] = (basis * n.normalized()).normalized()
		# emit triangles
		var hint_w := basis * (O + Vector3(0, 0.35, 0))
		for j in sv:
			for i in su:
				var p00: Vector3 = basis * (grid[j][i][0] as Vector3) + xf.origin
				var p10: Vector3 = basis * (grid[j][i + 1][0] as Vector3) + xf.origin
				var p11: Vector3 = basis * (grid[j + 1][i + 1][0] as Vector3) + xf.origin
				var p01: Vector3 = basis * (grid[j + 1][i][0] as Vector3) + xf.origin
				var n00: Vector3 = grid[j][i][1]
				var n10: Vector3 = grid[j][i + 1][1]
				var n11: Vector3 = grid[j + 1][i + 1][1]
				var n01: Vector3 = grid[j + 1][i][1]
				_smooth_tri(kind, p00, n00, p10, n10, p11, n11, hint_w)
				_smooth_tri(kind, p00, n00, p11, n11, p01, n01, hint_w)
	# top cap
	var c1 := xf * Vector3(-tx, h, -tz)
	var c2 := xf * Vector3(tx, h, -tz)
	var c3 := xf * Vector3(tx, h, tz)
	var c4 := xf * Vector3(-tx, h, tz)
	_quad(kind, c1, c2, c3, c4, basis * Vector3.UP)
	# wooden soffit under the eaves
	var s0 := xf * Vector3(-(bx - 0.06), -0.08, -(bz - 0.06))
	var s1 := xf * Vector3(bx - 0.06, -0.08, -(bz - 0.06))
	var s2 := xf * Vector3(bx - 0.06, -0.08, bz - 0.06)
	var s3 := xf * Vector3(-(bx - 0.06), -0.08, bz - 0.06)
	_quad("wood", s0, s1, s2, s3, basis * Vector3.DOWN)
	# eave fascia (thin wooden box frame)
	_box_xf("wood", xf * Transform3D(Basis.IDENTITY, Vector3(0, 0.0, bz - 0.03)), Vector3(bx * 2.0, 0.16, 0.16))
	_box_xf("wood", xf * Transform3D(Basis.IDENTITY, Vector3(0, 0.0, -(bz - 0.03))), Vector3(bx * 2.0, 0.16, 0.16))
	_box_xf("wood", xf * Transform3D(Basis.IDENTITY, Vector3(bx - 0.03, 0.0, 0)), Vector3(0.16, 0.16, bz * 2.0))
	_box_xf("wood", xf * Transform3D(Basis.IDENTITY, Vector3(-(bx - 0.03), 0.0, 0)), Vector3(0.16, 0.16, bz * 2.0))
	# hip ridges and upturned corner horns
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var ridge: Array[Vector3] = []
			for k in 5:
				var vv := float(k) / 4.0
				var hx := lerpf(bx, tx, vv)
				var hz := lerpf(bz, tz, vv)
				var flare := 1.0 + 0.06 * (1.0 - vv)
				var yy := h * pow(vv, 1.35) + upturn * pow(1.0 - vv, 2.0)
				var p := Vector3(sx * hx * flare, yy, sz * hz * flare)
				ridge.append(xf * p)
			for k in 4:
				var t := float(k) / 4.0
				var r0 := lerpf(0.13, 0.085, t)
				var r1 := lerpf(0.13, 0.085, t + 0.25)
				_cyl(hip_kind, ridge[k], ridge[k + 1], r0, r1, 6, false)
			var corner: Vector3 = ridge[0]
			var horn_len := (0.35 + 0.25 * upturn) * clampf(minf(bx, bz) / 2.0, 0.35, 1.0)
			var horn := Vector3(sx * 0.55, 0.75, sz * 0.55) * horn_len
			_cyl(horn_kind, corner, corner + basis * horn, 0.11 * clampf(minf(bx, bz) / 2.0, 0.4, 1.0), 0.02, 6, false)

# ---------------------------------------------------------------- collision helpers

func _add_box_collider(name_: String, center: Vector3, size: Vector3, basis := Basis.IDENTITY) -> void:
	var cs := CollisionShape3D.new()
	cs.name = name_
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	cs.transform = Transform3D(basis, center)
	_collider_body.add_child(cs)

# ---------------------------------------------------------------- commit

func _commit_meshes() -> void:
	# The carved stone scan (rock_08, 2 m real size) already carries the stone scale
	# (Materials scan_tile 2 m), so no extra detail multiplier is applied; without the scan
	# the old per-mesh detail scales stay as they were.
	var stone_scan := Materials.active_scan(STONE_KIND) != ""
	var defs := {
		"stone": [STONE_KIND, STONE_TINT, "StoneMesh", 1.0 if stone_scan else 1.9],
		"stone_dark": [STONE_KIND, STONE_DARK_TINT, "StoneDarkMesh", 1.0 if stone_scan else 1.7],
		"stone_moss": [STONE_KIND, MOSS_TINT, "StoneMossMesh", 1.0 if stone_scan else 2.3],
		"wood": ["wood", WOOD_TINT, "WoodMesh", 1.0],
		"roof_tile": ["roof_tile", ROOF_TINT, "RoofMesh", 1.0],
		"bronze": ["bronze", BRONZE_TINT, "BronzeMesh", 1.0],
		"bronze_disc": ["bronze_disc", BRONZE_DISC_RIM, "BronzeDiscMesh", 1.0],
		"spirit_glow": ["spirit_glow", GLOW_TINT, "GlowMesh", 1.0],
	}
	var holder := Node3D.new()
	holder.name = "Meshes"
	add_child(holder)
	for key in defs.keys():
		if not _tools.has(key):
			continue
		var st: SurfaceTool = _tools[key]
		# Index before committing: meshoptimizer can only build a LOD chain on indexed
		# surfaces, and the LODs must survive the vertex-colour bake.
		st.index()
		var mesh := st.commit() as ArrayMesh
		if mesh == null:
			continue
		var d: Array = defs[key]
		var kind := String(d[0])
		var is_stone := kind.begins_with("stone")
		if is_stone:
			# keep the unbaked indexed source so every preset re-bake works from the same
			# arrays (identical colours and LODs, no drift across presets)
			_stone_src[String(d[2])] = mesh
			mesh = _weather_mesh(mesh)
		else:
			mesh = _mesh_with_lods(mesh)
		var mi := MeshInstance3D.new()
		mi.name = String(d[2])
		mi.mesh = mesh
		var mat: Material
		if key == "bronze_disc":
			mat = _make_bronze_disc_material()
		else:
			mat = Materials.get_material(kind, d[1] as Color, true, float(d[3]))
			if is_stone:
				mat = _stone_surface_material(mat)
				_stone_meshes.append(mi)
		mi.material_override = mat
		holder.add_child(mi)
	_tools.clear()

# ---------------------------------------------------------------- weathered stone

## A copy of the shared stone material that reads vertex colour as albedo, so the temple's
## baked weathering colour shows without touching the library material props use.
func _stone_surface_material(base: Material) -> Material:
	var key := String(base.resource_name)
	if _stone_mat_cache.has(key):
		return _stone_mat_cache[key]
	var m := base.duplicate() as BaseMaterial3D
	if m == null:
		return base
	m.vertex_color_use_as_albedo = true
	_stone_mat_cache[key] = m
	return m

## Colour multiplier for one stone vertex: near-white pale carved stone, darker grime at the
## foot and little moss only at the foot, on up-facing ledges and on the shaded north (-Z)
## side. The moss patch edges are broken up by fine noise so they read ragged, never as a
## clean band. Deterministic (seeded noise + terrain height).
func _weather_color(p: Vector3, n: Vector3) -> Color:
	var h := p.y - _ground(p.x, p.z)
	var big := _weather_noise.get_noise_3d(p.x * 0.35, p.y * 0.2, p.z * 0.35) * 0.5 + 0.5
	var patch := _weather_noise.get_noise_3d(p.x * 1.7 + 31.7, p.y * 1.3, p.z * 1.7 - 12.3) * 0.5 + 0.5
	var edge := _weather_noise.get_noise_3d(p.x * 3.4 - 5.3, p.y * 3.1 + 4.1, p.z * 3.4 + 9.7) * 0.5 + 0.5
	var vary := _weather_noise.get_noise_3d(p.x * 0.55 + 7.1, p.y * 0.45, p.z * 0.55 - 3.3) * 0.5 + 0.5
	var col := Color.WHITE
	col *= 0.90 + 0.10 * vary
	var ragged := patch * 0.55 + edge * 0.45
	# foot: low ragged ring, greyer-green
	var foot := (1.0 - smoothstep(0.02, 0.18 + 0.14 * big, h)) * smoothstep(0.36, 0.70, ragged)
	# ledges: up-facing tops (slab ledges, broken caps), patchy
	var ledge := smoothstep(0.74, 0.94, n.y) * smoothstep(0.40, 0.74, ragged)
	# north side: faces looking away from the sun toward -Z, patchy up the side
	var north := smoothstep(0.42, 0.82, -n.z) * (1.0 - smoothstep(0.55, 0.95, n.y)) * smoothstep(0.55, 0.82, ragged) * 0.55
	var moss := clampf(maxf(foot, maxf(ledge, north)), 0.0, 1.0) * _stone_strength
	var dirt := (1.0 - smoothstep(0.0, 0.34 + 0.22 * big, h)) * 0.55 * _stone_strength
	col = col.lerp(_moss_lin, moss * 0.9)
	col = col.lerp(_dirt_lin, dirt * 0.45)
	return col

## Rebuilds an ArrayMesh with a COLOR array from its own vertices and normals, keeping the
## LOD chain: the arrays go through ImporterMesh so generate_lods() runs on the coloured,
## indexed surface instead of dropping the LODs like add_surface_from_arrays() did.
func _weather_mesh(src: ArrayMesh) -> ArrayMesh:
	var im := ImporterMesh.new()
	for s in src.get_surface_count():
		var arr := src.surface_get_arrays(s)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var norms: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		var colors := PackedColorArray()
		colors.resize(verts.size())
		for i in verts.size():
			var n := norms[i] if norms.size() == verts.size() else Vector3.UP
			colors[i] = _weather_color(verts[i], n)
		arr[Mesh.ARRAY_COLOR] = colors
		im.add_surface(src.surface_get_primitive_type(s), arr, [], {}, null)
	im.generate_lods(25.0, 60.0, [])
	return im.get_mesh()

## Rebuilds an indexed ArrayMesh through ImporterMesh so it carries a LOD chain.
func _mesh_with_lods(src: ArrayMesh) -> ArrayMesh:
	var im := ImporterMesh.new()
	for s in src.get_surface_count():
		im.add_surface(src.surface_get_primitive_type(s), src.surface_get_arrays(s), [], {}, null)
	im.generate_lods(25.0, 60.0, [])
	return im.get_mesh()

func _rebake_stone() -> void:
	for mi in _stone_meshes:
		if not is_instance_valid(mi) or mi.mesh == null:
			continue
		var src := _stone_src.get(String(mi.name)) as ArrayMesh
		if src != null:
			mi.mesh = _weather_mesh(src)

## graphics_options quality hook: low/medium soften the moss-and-dirt weathering,
## high/ultra/auto keep it full; unknown option keys are ignored. Re-baking is a one-off
## build-time cost, never a per-frame one.
func apply_preset(preset_name: String, _options: Dictionary = {}) -> void:
	var strength := 1.0
	match preset_name.to_lower():
		"low":
			strength = 0.45
		"medium":
			strength = 0.75
		_:
			strength = 1.0
	if is_equal_approx(strength, _stone_strength):
		return
	_stone_strength = strength
	_rebake_stone()

## The dais disc's own aged bronze: dark brown-olive vertex colours (dark bronze rim,
## worn bevel edge, verdigris only in patches) over a luminance-only grain derived from
## the CC0 rusty_metal_02 scan, whose orange/red hue is discarded; its normal map stays.
## Never touches the STONE materials or the shared Materials bronze instance.
func _make_bronze_disc_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.resource_name = "bronze_aged_disc"
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.albedo_color = Color(1, 1, 1)
	mat.metallic = 0.85
	mat.roughness = 0.55
	if _disc_lum_tex == null:
		_disc_lum_tex = _make_disc_lum_texture()
	if _disc_lum_tex != null:
		mat.albedo_texture = _disc_lum_tex
	var nor_path := "res://assets/polyhaven/textures/rusty_metal_02/rusty_metal_02_nor_gl_1k.jpg"
	if ResourceLoader.exists(nor_path):
		mat.normal_enabled = true
		mat.normal_texture = load(nor_path) as Texture2D
		mat.normal_scale = 1.2
	mat.uv1_triplanar = true
	mat.uv1_world_triplanar = true
	mat.uv1_triplanar_sharpness = 4.0
	mat.uv1_scale = Vector3.ONE * 2.0
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return mat

## Builds (once) a grayscale grain texture from the rusty_metal_02 diffuse scan using
## only its per-pixel luminance around a neutral mean, so no orange/red hue reaches the
## disc's albedo. Deterministic, 256x256.
static func _make_disc_lum_texture() -> ImageTexture:
	var diff_path := "res://assets/polyhaven/textures/rusty_metal_02/rusty_metal_02_diff_1k.jpg"
	if not ResourceLoader.exists(diff_path):
		return null
	var tex := load(diff_path) as Texture2D
	if tex == null:
		return null
	var img := tex.get_image()
	if img == null:
		return null
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGB8)
	img.resize(256, 256, Image.INTERPOLATE_BILINEAR)
	var w := img.get_width()
	var h := img.get_height()
	var lum := PackedFloat32Array()
	lum.resize(w * h)
	var mean := 0.0
	for y in h:
		for x in w:
			var c := img.get_pixel(x, y)
			var l := c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			lum[y * w + x] = l
			mean += l
	mean /= float(w * h)
	for y in h:
		for x in w:
			var l := lum[y * w + x]
			var v := clampf(0.88 + (l - mean) * 1.6, 0.40, 1.0)
			img.set_pixel(x, y, Color(v, v, v))
	return ImageTexture.create_from_image(img)
