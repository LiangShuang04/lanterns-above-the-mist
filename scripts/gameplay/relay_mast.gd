class_name RelayMast
extends StaticBody3D
## A dormant spirit beacon: a carved stone-and-wood beacon pillar (Sculta model, with a
## box-built fallback) holding a stone bowl with a dim pearl. Awakening it lights the
## pearl jade and makes it the respawn beacon (Encounters handles the interaction).

const LIT_COLOR := Color(0.55, 1.0, 0.78)
const DARK_COLOR := Color(0.80, 0.82, 0.78)
const PROMPT_AWAKEN := "[E]  Awaken spirit beacon"
const PROMPT_CURRENT := "[E]  Make this your spirit beacon"
const MODEL_PATH := "res://assets/items/own/beacon_mast.glb"
const PEARL_SEGMENTS := 36
const PEARL_RINGS := 18
## Scan assets already used by the world dressing: mossy rocks (rock_moss_set_02 via the
## rock_moss_set_01 need) and moss sprigs (moss_01 via the moss_patch need); grass tufts are
## real blade geometry built with Scenery's grass-blade mesh (not alpha cards). Meshes and
## materials are cached, so every mast shares them.
const STONE_SCAN := "rock_moss_set_01"
const MOSS_SCAN := "moss_patch"
const STONE_TINT := Color(0.80, 0.88, 0.72)
const MOSS_TINT := Color(0.76, 0.92, 0.66)
const TUFT_SEEDS := [601, 602, 603]
const TUFT_BLADES := 18
const TUFT_BUILD_HEIGHT := 0.24
const FOOT_VISIBILITY_RANGE := 42.0
const FOOT_VISIBILITY_FADE := 4.0

static var _model_scene: PackedScene
static var _model_checked := false
static var _pearl_cloud: NoiseTexture2D
static var _scan_parts: Dictionary = {}
static var _stone_mat: Material
static var _moss_mat: Material
static var _tuft_mat: StandardMaterial3D
static var _tuft_meshes: Array = []

var relay_id := ""
var display_name := ""
var xp_bonus := 25
var lit := false
var current := false
var lamp_mat: StandardMaterial3D
var light: OmniLight3D
var _built := false

func _ready() -> void:
	add_to_group("interactable")
	add_to_group("relay_mast")
	add_to_group("spirit_beacon")
	if not _built:
		_build()

func _build() -> void:
	_built = true
	name = "Beacon_%s" % relay_id
	collision_layer = 1
	collision_mask = 1
	if not _build_model():
		_build_box_fallback()
	_build_foot_dressing()
	lamp_mat = _make_lamp_material()
	var lamp := MeshInstance3D.new()
	lamp.name = "Lamp"
	var lamp_mesh := SphereMesh.new()
	lamp_mesh.radius = 0.14
	lamp_mesh.height = 0.28
	lamp_mesh.radial_segments = PEARL_SEGMENTS
	lamp_mesh.rings = PEARL_RINGS
	lamp.mesh = lamp_mesh
	lamp.material_override = lamp_mat
	lamp.position = Vector3(0, 2.46, 0)
	add_child(lamp)
	light = OmniLight3D.new()
	light.name = "LampLight"
	light.position = Vector3(0, 2.46, 0)
	light.omni_range = 6.5
	light.light_energy = 0.0
	light.light_color = LIT_COLOR
	add_child(light)
	var collider := CollisionShape3D.new()
	collider.name = "CollisionShape3D"
	var shape := BoxShape3D.new()
	shape.size = Vector3(0.5, 2.6, 0.5)
	collider.shape = shape
	collider.position = Vector3(0, 1.3, 0)
	add_child(collider)
	_refresh_lamp()

## Soft inner cloud for the pearl: one seamless noise texture shared by every mast,
## used as the albedo and emission map so both unlit and lit states are cloudy, not flat.
static func pearl_cloud() -> NoiseTexture2D:
	if _pearl_cloud == null:
		var n := FastNoiseLite.new()
		n.seed = 171
		n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		n.frequency = 0.014
		n.fractal_octaves = 3
		var g := Gradient.new()
		g.set_color(0, Color(0.60, 0.62, 0.60))
		g.set_color(1, Color(1.0, 1.0, 0.97))
		var t := NoiseTexture2D.new()
		t.width = 256
		t.height = 256
		t.seamless = true
		t.generate_mipmaps = true
		t.noise = n
		t.color_ramp = g
		_pearl_cloud = t
	return _pearl_cloud

## Milky, cloudy spirit pearl: bright pearl albedo with a faint cloud map, soft clearcoat
## reflection, rim light, backlight and subsurface scatter so it reads translucent; the
## emission map is the same cloud, so lit states glow from inside instead of flat green.
func _make_lamp_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.resource_name = "beacon_pearl"
	var cloud := pearl_cloud()
	m.albedo_texture = cloud
	m.albedo_color = DARK_COLOR
	m.roughness = 0.34
	m.metallic = 0.0
	m.metallic_specular = 0.55
	m.uv1_scale = Vector3(1.6, 1.0, 1.0)
	m.rim_enabled = true
	m.rim = 0.45
	m.rim_tint = 0.65
	m.clearcoat_enabled = true
	m.clearcoat = 0.55
	m.clearcoat_roughness = 0.3
	m.subsurf_scatter_enabled = true
	m.subsurf_scatter_strength = 0.55
	m.backlight_enabled = true
	m.backlight = Color(0.55, 0.58, 0.52)
	m.emission_enabled = true
	m.emission = DARK_COLOR
	m.emission_energy_multiplier = 0.1
	m.emission_texture = cloud
	m.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
	return m

## Scan parts for a key, cached once for all masts (ScanLibrary also caches them).
static func _parts_for(key: String) -> Array:
	if not _scan_parts.has(key):
		_scan_parts[key] = ScanLibrary.meshes(key)
	return _scan_parts[key]

## Shared tinted copy of a scan's own textured material (keeps its albedo/normal/roughness
## maps, tints it mossy); falls back to the Materials library stone if the scan has no material.
static func _tinted_scan_material(parts: Array, tint: Color, mat_name: String) -> Material:
	var base: Material = null
	if not parts.is_empty():
		var first: Dictionary = parts[0]
		var mats: Variant = first.get("materials", [])
		if mats is Array and not (mats as Array).is_empty():
			base = (mats as Array)[0] as Material
		if base == null:
			base = first.get("material", null) as Material
	if base is BaseMaterial3D:
		var out := (base as BaseMaterial3D).duplicate() as BaseMaterial3D
		out.albedo_color = tint
		out.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
		out.cull_mode = BaseMaterial3D.CULL_BACK
		out.resource_name = mat_name
		return out
	return Materials.get_material("stone", tint, false, 1.0)

## Real grass-blade tuft mesh (no alpha cards): one cached Mesh per variant, shared by all masts.
static func _tuft_mesh(index: int) -> Mesh:
	while _tuft_meshes.size() <= index:
		var i := _tuft_meshes.size()
		var seed_value := int(TUFT_SEEDS[i % TUFT_SEEDS.size()]) + i * 7
		_tuft_meshes.append(Scenery._fallback_grass_mesh(seed_value, TUFT_BLADES, TUFT_BUILD_HEIGHT))
	return _tuft_meshes[index] as Mesh

## Shared vertex-coloured blade material (root-to-tip gradient in the mesh's vertex colours).
static func _grass_material() -> StandardMaterial3D:
	if _tuft_mat == null:
		var m := StandardMaterial3D.new()
		m.resource_name = "foot_grass_blades"
		m.vertex_color_use_as_albedo = true
		m.albedo_color = Color(0.92, 1.0, 0.82)
		m.roughness = 0.9
		m.metallic = 0.0
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.backlight_enabled = true
		m.backlight = Color(0.18, 0.26, 0.09)
		_tuft_mat = m
	return _tuft_mat

## Small mossy stones, real grass-blade tufts and moss sprigs around the pillar foot, half
## sunk into the ground. Every mesh and material is shared by all masts; nothing changes the
## collider, and everything fades out beyond FOOT_VISIBILITY_RANGE.
func _build_foot_dressing() -> void:
	var root := Node3D.new()
	root.name = "FootDressing"
	add_child(root)
	var rock_parts := _parts_for(STONE_SCAN)
	if _stone_mat == null:
		_stone_mat = _tinted_scan_material(rock_parts, STONE_TINT, "foot_stone_mossy")
	var rocks := [
		[1, 0.42, 0.415, 0.135, -0.048, 0.5],
		[6, 1.72, 0.455, 0.105, -0.036, 2.1],
		[1, 3.05, 0.425, 0.150, -0.052, 4.0],
		[6, 4.55, 0.470, 0.112, -0.038, 5.3],
	]
	for i in rocks.size():
		var r: Array = rocks[i]
		_add_scan_part(root, "Stone%d" % i, rock_parts, int(r[0]), float(r[1]), float(r[2]), float(r[3]), float(r[4]), float(r[5]), true, true, _stone_mat)
	var tufts := [
		[0, 1.08, 0.500, 0.205, -0.012, 0.3],
		[2, 2.55, 0.540, 0.170, -0.010, 1.9],
		[1, 5.30, 0.510, 0.230, -0.012, 4.2],
	]
	for i in tufts.size():
		var g: Array = tufts[i]
		_add_tuft(root, i, float(g[1]), float(g[2]), float(g[3]), float(g[5]))
	var moss_parts := _parts_for(MOSS_SCAN)
	if _moss_mat == null:
		_moss_mat = _tinted_scan_material(moss_parts, MOSS_TINT, "foot_moss")
	# three little moss clusters of three sprigs each, low on the ground beside the plinth
	var sprigs := [
		[0, 0.02, 0.468, 0.052, 0.1], [2, 0.09, 0.492, 0.044, 1.2], [5, 0.06, 0.512, 0.058, 2.4],
		[1, 2.36, 0.486, 0.048, 0.7], [4, 2.44, 0.508, 0.056, 1.8], [7, 2.40, 0.464, 0.050, 3.1],
		[3, 3.78, 0.472, 0.055, 2.0], [6, 3.85, 0.496, 0.046, 0.4], [9, 3.80, 0.518, 0.052, 3.6],
	]
	for i in sprigs.size():
		var mo: Array = sprigs[i]
		_add_scan_part(root, "Moss%d" % i, moss_parts, int(mo[0]), float(mo[1]), float(mo[2]), float(mo[3]), -0.004, float(mo[4]), true, false, _moss_mat)

func _add_scan_part(parent: Node3D, node_name: String, parts: Array, part_index: int, angle: float, radius: float, target: float, y_base: float, yaw: float, by_height: bool, shadows: bool, mat_override: Material = null) -> void:
	if parts.is_empty():
		return
	var part: Dictionary = parts[clampi(part_index, 0, parts.size() - 1)]
	var mesh := part.get("mesh", null) as Mesh
	if mesh == null:
		return
	var local: Transform3D = part.get("local", Transform3D.IDENTITY)
	var box: AABB = local * mesh.get_aabb()
	if box.size == Vector3.ZERO:
		return
	var extent := box.size.y if by_height else maxf(box.size.x, box.size.z)
	if extent <= 0.0001:
		return
	var sc := target / extent
	var center := box.get_center()
	var inner := Transform3D(Basis.IDENTITY, Vector3(-center.x, -box.position.y, -center.z)) * local
	var basis := Basis(Vector3.UP, yaw).scaled(Vector3.ONE * sc)
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	if mat_override != null:
		for s in mesh.get_surface_count():
			mi.set_surface_override_material(s, mat_override)
	mi.transform = Transform3D(basis, Vector3(cos(angle) * radius, y_base, sin(angle) * radius)) * inner
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = FOOT_VISIBILITY_RANGE
	mi.visibility_range_end_margin = FOOT_VISIBILITY_FADE
	mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	parent.add_child(mi)

func _add_tuft(parent: Node3D, index: int, angle: float, radius: float, height: float, yaw: float) -> void:
	var mesh := _tuft_mesh(index)
	if mesh == null:
		return
	var box := mesh.get_aabb()
	if box.size.y <= 0.0001:
		return
	var sc := height / box.size.y
	var mi := MeshInstance3D.new()
	mi.name = "Tuft%d" % index
	mi.mesh = mesh
	mi.material_override = _grass_material()
	mi.transform = Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3.ONE * sc), Vector3(cos(angle) * radius, -0.012, sin(angle) * radius))
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = FOOT_VISIBILITY_RANGE
	mi.visibility_range_end_margin = FOOT_VISIBILITY_FADE
	mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	parent.add_child(mi)

## One shared model scene for every mast (the imported mesh is shared by all instances).
static func shared_model() -> PackedScene:
	if not _model_checked:
		_model_checked = true
		if ResourceLoader.exists(MODEL_PATH):
			_model_scene = load(MODEL_PATH) as PackedScene
	return _model_scene

## Builds the carved beacon mesh under the mast; false when the model is missing so
## _build() falls back to the old box pillar.
func _build_model() -> bool:
	var scene := shared_model()
	if scene == null:
		return false
	var instance := scene.instantiate() as Node3D
	if instance == null:
		return false
	instance.name = "MastModel"
	Materials.dress(instance)
	add_child(instance)
	return true

## The original box-built pillar (base, step, post, bands, dish, roof), kept as fallback.
func _build_box_fallback() -> void:
	var stone := StandardMaterial3D.new()
	stone.albedo_color = Color(0.44, 0.42, 0.38)
	stone.roughness = 0.95
	var dark_stone := StandardMaterial3D.new()
	dark_stone.albedo_color = Color(0.33, 0.32, 0.30)
	dark_stone.roughness = 0.92
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.33, 0.23, 0.14)
	wood.roughness = 0.9
	var base := MeshInstance3D.new()
	var base_mesh := BoxMesh.new()
	base_mesh.size = Vector3(0.86, 0.18, 0.86)
	base.mesh = base_mesh
	base.material_override = stone
	base.position = Vector3(0, 0.09, 0)
	add_child(base)
	var step := MeshInstance3D.new()
	var step_mesh := BoxMesh.new()
	step_mesh.size = Vector3(0.58, 0.14, 0.58)
	step.mesh = step_mesh
	step.material_override = dark_stone
	step.position = Vector3(0, 0.25, 0)
	add_child(step)
	var post := MeshInstance3D.new()
	var post_mesh := CylinderMesh.new()
	post_mesh.top_radius = 0.065
	post_mesh.bottom_radius = 0.095
	post_mesh.height = 1.9
	post_mesh.radial_segments = 10
	post_mesh.rings = 1
	post.mesh = post_mesh
	post.material_override = wood
	post.position = Vector3(0, 1.25, 0)
	add_child(post)
	for band_i in 2:
		var band := MeshInstance3D.new()
		var band_mesh := BoxMesh.new()
		band_mesh.size = Vector3(0.28, 0.05, 0.28)
		band.mesh = band_mesh
		band.material_override = dark_stone
		band.position = Vector3(0, 0.75 + band_i * 0.5, 0)
		band.rotation.y = band_i * 0.6
		add_child(band)
	var dish := MeshInstance3D.new()
	var dish_mesh := CylinderMesh.new()
	dish_mesh.top_radius = 0.26
	dish_mesh.bottom_radius = 0.12
	dish_mesh.height = 0.16
	dish_mesh.radial_segments = 12
	dish_mesh.rings = 1
	dish.mesh = dish_mesh
	dish.material_override = stone
	dish.position = Vector3(0, 2.28, 0)
	add_child(dish)
	var roof := MeshInstance3D.new()
	var roof_mesh := BoxMesh.new()
	roof_mesh.size = Vector3(0.54, 0.09, 0.54)
	roof.mesh = roof_mesh
	roof.material_override = dark_stone
	roof.position = Vector3(0, 2.68, 0)
	add_child(roof)

## `is_current` = the beacon you woke at (bright jade); awakened but not current stays dim.
func set_lit(on: bool, is_current := false) -> void:
	lit = on
	current = on and is_current
	_refresh_lamp()

func is_interactable() -> bool:
	return true

func prompt() -> String:
	if current:
		return ""
	if lit:
		return PROMPT_CURRENT
	return PROMPT_AWAKEN

func _refresh_lamp() -> void:
	if lamp_mat == null:
		return
	if not lit:
		lamp_mat.albedo_color = DARK_COLOR
		lamp_mat.emission = DARK_COLOR
		lamp_mat.emission_energy_multiplier = 0.1
		light.light_energy = 0.0
		light.light_color = LIT_COLOR
	elif current:
		lamp_mat.albedo_color = LIT_COLOR
		lamp_mat.emission = LIT_COLOR
		lamp_mat.emission_energy_multiplier = 3.2
		light.light_energy = 2.0
		light.light_color = LIT_COLOR
	else:
		lamp_mat.albedo_color = LIT_COLOR
		lamp_mat.emission = LIT_COLOR
		lamp_mat.emission_energy_multiplier = 1.0
		light.light_energy = 0.55
		light.light_color = LIT_COLOR
