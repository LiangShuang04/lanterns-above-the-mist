class_name GrassField
extends "res://addons/terrain_3d/extras/particle_example/terrain_3D_particles.gd"
## Dense wind-blown grass blades around the camera, built on Terrain3D's particle example
## (MIT): a grid of GPU particle cells follows the camera, each particle reads the terrain
## height / colour / control maps in the particle shader so blades only grow on the grass
## and forest floor layers, never on paving, mud, rock, steep slopes, inside ruin rects or
## in the spirit spring. Two or three blade colours are tinted by the terrain colour map
## under each tuft, wind gusts move across the field, and the field fades out smoothly
## before max_dist. Presets: low off, medium sparse, high, ultra densest.

const PROCESS_SHADER := "res://shaders/grass_field_particles.gdshader"
const BLADE_SHADER := "res://shaders/grass_field.gdshader"
const MAX_RUIN_RECTS := 20
const CELL_WIDTH := 32.0
const GRID_WIDTH := 3
const SLOPE_MIN := 0.86
const SPRING_RADIUS := 2.75
const HEIGHT_MIN := 0.16
const HEIGHT_MAX := 0.30
const CLOD_BOOST := 0.15
const BLADES_PER_TUFT := 12
const BLADE_WIDTH := 0.008

## Fade ends between 30 and 45 m; lower presets are sparser and fade sooner.
const PRESETS := {
	"low": {"enabled": false, "spacing": 0.5, "max_dist": 0.0, "fade": 0.45, "fps": 10},
	"medium": {"enabled": true, "spacing": 0.5, "max_dist": 34.0, "fade": 0.45, "fps": 12},
	"high": {"enabled": true, "spacing": 0.36, "max_dist": 40.0, "fade": 0.45, "fps": 15},
	"ultra": {"enabled": true, "spacing": 0.25, "max_dist": 45.0, "fade": 0.42, "fps": 15},
}

var preset := "high"
var enabled := true
var max_dist := 40.0
var grass_layer := -1
var forest_layer := -1

var _world: Node3D
var _process_mat: ShaderMaterial
var _blade_mat: ShaderMaterial
var _ruin_rects: Array[Rect2] = []
var _spring := Vector3.ZERO
var _configured := false

static func install(world: Node3D) -> Node:
	var existing := world.get_node_or_null("GrassField")
	if existing != null:
		return existing
	var g := GrassField.new()
	g.name = "GrassField"
	var terrain := world.get_node_or_null("Terrain") as Terrain3D
	if terrain != null and terrain.data != null:
		g._setup(world, terrain)
	world.add_child(g)
	return g

## Terrain texture ids of the layers grass may grow on: (grass, forest floor), -1 if absent.
static func grass_layers(terrain: Terrain3D) -> Vector2i:
	if terrain == null:
		return Vector2i(-1, -1)
	var slots := GroundPaint.layer_slots(terrain)
	var g := -1
	var f := -1
	if slots.size() > GroundPaint.LAYER_GRASS:
		g = slots[GroundPaint.LAYER_GRASS]
	if slots.size() > GroundPaint.LAYER_FOREST:
		f = slots[GroundPaint.LAYER_FOREST]
	return Vector2i(g, f)

## CPU mirror of the particle shader's filters, used by tests and tools: true where a
## blade may grow at (x, z): grass or forest floor control layer, slope below the cutoff,
## outside the ruin rects and outside the spirit spring.
static func is_grassy(data: Terrain3DData, layers: Vector2i, x: float, z: float,
		rects: Array[Rect2] = [], spring: Vector3 = Vector3.ZERO, spring_radius: float = 0.0,
		slope_min: float = SLOPE_MIN) -> bool:
	if data == null or (layers.x < 0 and layers.y < 0):
		return false
	var p := Vector3(x, 0.0, z)
	var b := data.get_control_base_id(p)
	var o := data.get_control_overlay_id(p)
	var blend := data.get_control_blend(p)
	var base_ok := (layers.x >= 0 and b == layers.x) or (layers.y >= 0 and b == layers.y)
	var over_ok := (layers.x >= 0 and o == layers.x) or (layers.y >= 0 and o == layers.y)
	if base_ok == false and blend < 0.70:
		return false
	if over_ok == false and blend >= 0.30:
		return false
	var hx := (data.get_height(Vector3(x + 1.0, 0.0, z)) - data.get_height(Vector3(x - 1.0, 0.0, z))) * 0.5
	var hz := (data.get_height(Vector3(x, 0.0, z + 1.0)) - data.get_height(Vector3(x, 0.0, z - 1.0))) * 0.5
	var ny := 1.0 / sqrt(1.0 + hx * hx + hz * hz)
	if ny < slope_min:
		return false
	for r in rects:
		if r.has_point(Vector2(x, z)):
			return false
	if spring_radius > 0.0 and spring != Vector3.ZERO and Vector2(x, z).distance_to(Vector2(spring.x, spring.z)) < spring_radius:
		return false
	return true

func _setup(world: Node3D, terrain_node: Terrain3D) -> void:
	_world = world
	var layers := GrassField.grass_layers(terrain_node)
	grass_layer = layers.x
	forest_layer = layers.y
	_ruin_rects.clear()
	var raw_rects: Variant = world.get("ruin_rects")
	if raw_rects is Array:
		for r in raw_rects:
			if r is Rect2:
				_ruin_rects.append(r as Rect2)
	_spring = Vector3.ZERO
	var scenery := world.get_node_or_null("Scenery")
	if scenery != null and "spring_position" in scenery:
		var sp: Variant = scenery.get("spring_position")
		if sp is Vector3:
			_spring = sp as Vector3

	_process_mat = _make_process_material()
	_blade_mat = _make_blade_material()

	# Configure the base Terrain3D particle grid before assigning terrain (whose setter
	# builds the grid).
	shadow_mode = GeometryInstance3D.ShadowCastingSetting.SHADOW_CASTING_SETTING_OFF
	process_material = _process_mat
	mesh = _build_tuft_mesh()
	mesh_material_override = _blade_mat
	cell_width = CELL_WIDTH
	grid_width = GRID_WIDTH
	instance_spacing = float(PRESETS[preset]["spacing"])
	process_fixed_fps = int(PRESETS[preset]["fps"])
	self.terrain = terrain_node
	_configured = true

func _ready() -> void:
	add_to_group("graphics_options")
	super._ready()
	if _configured:
		apply_preset(preset, {})

## The base script resets max_dist to the grid radius every tick; keep our preset fade.
func _update_process_parameters() -> void:
	super._update_process_parameters()
	if _process_mat != null:
		var rid := _process_mat.get_rid()
		if rid.is_valid():
			RenderingServer.material_set_param(rid, "max_dist", max_dist if enabled else 1.0)
			RenderingServer.material_set_param(rid, "distance_fade_ammount", float(PRESETS[preset]["fade"]))

func _make_process_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load(PROCESS_SHADER) as Shader
	var fn := FastNoiseLite.new()
	fn.seed = 4271
	fn.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	fn.frequency = 0.05
	fn.fractal_octaves = 2
	var noise := NoiseTexture2D.new()
	noise.width = 256
	noise.height = 256
	noise.seamless = true
	noise.noise = fn
	mat.set_shader_parameter("main_noise", noise)
	mat.set_shader_parameter("main_noise_scale", 0.045)
	mat.set_shader_parameter("position_offset", Vector3.ZERO)
	mat.set_shader_parameter("align_to_normal", true)
	mat.set_shader_parameter("normal_strength", 0.25)
	mat.set_shader_parameter("random_rotation", true)
	mat.set_shader_parameter("random_spacing", 0.65)
	mat.set_shader_parameter("min_scale", Vector3(0.85, HEIGHT_MIN, 0.85))
	mat.set_shader_parameter("max_scale", Vector3(1.3, HEIGHT_MAX, 1.3))
	mat.set_shader_parameter("noise_scale", 0.011)
	mat.set_shader_parameter("wind_speed", 0.05)
	mat.set_shader_parameter("wind_strength", 0.9)
	mat.set_shader_parameter("wind_dithering", 4.0)
	mat.set_shader_parameter("wind_direction", Vector2(1.0, 0.35))
	mat.set_shader_parameter("clod_scale_boost", CLOD_BOOST)
	mat.set_shader_parameter("clod_min_threshold", 0.45)
	mat.set_shader_parameter("clod_max_threshold", 0.85)
	mat.set_shader_parameter("patch_min_threshold", 0.26)
	mat.set_shader_parameter("patch_max_threshold", 0.52)
	mat.set_shader_parameter("density_cut", 0.38)
	mat.set_shader_parameter("density_dither", 0.28)
	mat.set_shader_parameter("layer_a", grass_layer)
	mat.set_shader_parameter("layer_b", forest_layer)
	mat.set_shader_parameter("condition_dither_range", 0.18)
	mat.set_shader_parameter("surface_slope_min", SLOPE_MIN)
	mat.set_shader_parameter("distance_fade_ammount", float(PRESETS[preset]["fade"]))
	mat.set_shader_parameter("max_dist", float(PRESETS[preset]["max_dist"]))
	var spring_radius := 0.0
	var center := Vector2.ZERO
	if _spring != Vector3.ZERO:
		center = Vector2(_spring.x, _spring.z)
		spring_radius = SPRING_RADIUS
	mat.set_shader_parameter("spring_center", center)
	mat.set_shader_parameter("spring_radius", spring_radius)
	var rect_data := PackedFloat32Array()
	rect_data.resize(MAX_RUIN_RECTS * 4)
	rect_data.fill(0.0)
	var count := mini(_ruin_rects.size(), MAX_RUIN_RECTS)
	for i in count:
		var r: Rect2 = _ruin_rects[i]
		rect_data[i * 4] = r.position.x
		rect_data[i * 4 + 1] = r.position.y
		rect_data[i * 4 + 2] = r.end.x
		rect_data[i * 4 + 3] = r.end.y
	mat.set_shader_parameter("ruin_rects", rect_data)
	mat.set_shader_parameter("ruin_count", count)
	return mat

func _make_blade_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load(BLADE_SHADER) as Shader
	mat.set_shader_parameter("wind_direction", Vector2(1.0, 0.35))
	mat.set_shader_parameter("bend_scale", 1.15)
	mat.set_shader_parameter("col_deep", Color(0.26, 0.37, 0.13))
	mat.set_shader_parameter("col_fresh", Color(0.40, 0.52, 0.19))
	mat.set_shader_parameter("col_dry", Color(0.58, 0.55, 0.27))
	mat.set_shader_parameter("backlight_tint", Color(0.60, 0.70, 0.28))
	mat.set_shader_parameter("backlight_amount", 0.75)
	mat.set_shader_parameter("roughness", 0.9)
	mat.set_shader_parameter("tip_brighten", 0.38)
	return mat

## A soft tuft of 12 thin, curved blades, 1 m tall so the particle shader's y scale is the
## blade height in metres. Vertex colour is a grayscale root-to-tip gradient (root slightly
## darker than the ground, tip lighter), multiplied by the terrain colour map under the tuft.
func _build_tuft_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for bi in BLADES_PER_TUFT:
		var k := float(bi)
		var a := k * 2.399963 + 0.35
		var dir := Vector2(cos(a), sin(a))
		var side := Vector2(-dir.y, dir.x)
		var root_r := 0.03 + 0.13 * sqrt((k + 0.5) / float(BLADES_PER_TUFT))
		var root := dir * root_r
		var lean := 0.16 + 0.14 * float((bi * 5) % 7) / 6.0
		var hf := 0.72 + 0.28 * float((bi * 7) % 11) / 10.0
		var w := BLADE_WIDTH + 0.003 * float((bi * 3) % 3) / 2.0
		var levels := [
			[0.0, 1.0],
			[0.55, 0.62],
			[1.0, 0.0],
		]
		var centers: Array = []
		var widths: Array = []
		for lv in levels:
			var t: float = lv[0]
			var bend := t * t
			var c := Vector3(root.x + dir.x * lean * bend, t * hf, root.y + dir.y * lean * bend)
			centers.append(c)
			widths.append(w * float(lv[1]))
		var c0: Vector3 = centers[0]
		var c1: Vector3 = centers[1]
		var c2: Vector3 = centers[2]
		var w0: float = widths[0]
		var w1: float = widths[1]
		var shade := float((bi * 5) % 3) * 0.03
		var vc0 := Color(0.72 + shade, 0.74 + shade, 0.68 + shade, 1.0)
		var vc1 := Color(0.88 + shade, 0.90 + shade, 0.86 + shade, 1.0)
		var vct := Color(1.0, 1.0, 1.0, 1.0)
		var l0 := c0 - Vector3(side.x, 0.0, side.y) * w0
		var r0 := c0 + Vector3(side.x, 0.0, side.y) * w0
		var l1 := c1 - Vector3(side.x, 0.0, side.y) * w1
		var r1 := c1 + Vector3(side.x, 0.0, side.y) * w1
		_tri(st, l0, r0, r1, vc0, vc0, vc1, Vector3.UP)
		_tri(st, l0, r1, l1, vc0, vc1, vc1, Vector3.UP)
		_tri(st, l1, r1, c2, vc1, vc1, vct, Vector3.UP)
	return st.commit()

static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, ca: Color, cb: Color, cc: Color, n: Vector3) -> void:
	for pair in [[a, ca], [b, cb], [c, cc]]:
		var p: Vector3 = pair[0]
		var col: Color = pair[1]
		st.set_normal(n)
		st.set_color(col)
		st.add_vertex(p)

## Grassy quality presets: low off, medium sparse, high, ultra densest. Respects the
## view_distance option; unknown keys are ignored. Also called by GraphicsPresets.
func apply_preset(preset_name: String, options: Dictionary = {}) -> void:
	var key := preset_name.to_lower()
	if key == "auto" or not PRESETS.has(key):
		key = GraphicsPresets.resolve_preset(preset_name)
		if not PRESETS.has(key):
			key = "high"
	preset = key
	var spec: Dictionary = PRESETS[key]
	var view := 1.0
	if options != null and options.has("view_distance"):
		var v: Variant = options["view_distance"]
		if typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
			view = clampf(float(v), 0.5, 1.5)
	enabled = bool(spec["enabled"])
	max_dist = 0.0
	if enabled:
		max_dist = clampf(float(spec["max_dist"]) * view, 30.0, 45.0)
	if _process_mat != null:
		_process_mat.set_shader_parameter("max_dist", max_dist if enabled else 1.0)
		_process_mat.set_shader_parameter("distance_fade_ammount", float(spec["fade"]))
	visible = enabled
	if particle_nodes.is_empty():
		set_physics_process(false)
		return
	if enabled:
		var spacing := float(spec["spacing"])
		if absf(instance_spacing - spacing) > 0.001:
			instance_spacing = spacing
		var fps := int(spec["fps"])
		if process_fixed_fps != fps:
			process_fixed_fps = fps
		set_physics_process(true)
		last_pos = Vector3.ZERO
	for p in particle_nodes:
		if p == null or not is_instance_valid(p):
			continue
		p.visible = enabled
		p.emitting = enabled
	if enabled:
		for p in particle_nodes:
			if p != null and is_instance_valid(p):
				p.restart(true)
