extends StaticBody3D
## The pill kiln near the start: an old cast-bronze cauldron on a ring of uneven bevelled
## hearth stones with a few grassy gaps, an ash bed with glowing charcoal, 5-7 additive-free
## billboard flame tongues around the pot's foot (CC0 flame_05.png tinted deep orange with a
## yellow core so the fire holds its colour in daylight), thin smoke and sparks, and a dark
## simmering brew in the pot with slow bubbles and faint steam (stronger while refining).
## Every heat-driven material and emitter is per furnace, so set_heat on one never touches
## another. Reached as Herbs.Furnace (preload alias in herbs.gd; story 019).

const CAULDRON_PATH := "res://assets/items/models/quaternius/Cauldron.gltf"
const CAULDRON_SCALE := 1.25
const CAULDRON_Y := 0.18
const BRONZE := Color(0.34, 0.23, 0.12)
const STONE_TINT := Color(0.44, 0.41, 0.36)
const EMBER := Color(1.0, 0.42, 0.12)
const RUST := "res://assets/polyhaven/textures/rusty_metal_02/rusty_metal_02_%s_1k.%s"
const HEARTH_IN := 0.55
const HEARTH_OUT := 0.8
const HEARTH_TOP := 0.24
const STONES := 11
const ASH_TOP := 0.165
const EMBER_COUNT := 11
const BREW_Y := 1.145
const BREW_RADIUS := 0.5
const FX_DIR := "res://assets/items/fx/"
const SMOKE_TEXTURE := FX_DIR + "twirl_02.png"
const SPARK_TEXTURE := FX_DIR + "spark_05.png"
const FLAME_CUTOFF := 45.0
const SMOKE_CUTOFF := 38.0
const SPARK_CUTOFF := 38.0
const STEAM_CUTOFF := 34.0
const BREW_CUTOFF := 45.0
const EMBER_SHADER := """shader_type spatial;
uniform float energy = 0.5;
uniform vec3 hot_color : source_color = vec3(1.0, 0.38, 0.09);
uniform vec3 char_color : source_color = vec3(0.05, 0.045, 0.04);
uniform vec3 ash_color : source_color = vec3(0.17, 0.14, 0.115);
varying float v_heat;
void vertex() {
	v_heat = COLOR.r;
}
void fragment() {
	float crack = smoothstep(0.42, 0.8, v_heat);
	float live = crack * (0.8 + 0.2 * sin(TIME * 2.7 + v_heat * 9.0));
	ALBEDO = mix(char_color, ash_color, smoothstep(0.0, 0.45, v_heat)) * (1.0 - crack * 0.55);
	ROUGHNESS = 0.92;
	METALLIC = 0.0;
	EMISSION = hot_color * live * energy;
}
"""
## Cast bronze for the cauldron: darker and less even than a flat tint, soot on the belly
## facing the fire, worn bright metal on the rim and two ring bands, verdigris in the
## creases, the rusty_metal_02 normal scan at low depth. Local mesh units (y -0.003..0.813).
const BRONZE_SHADER := """shader_type spatial;
render_mode diffuse_burley;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D verdigris_tex : filter_linear_mipmap;
uniform sampler2D noise_tex : filter_linear_mipmap;
uniform float normal_depth = 0.22;
uniform vec3 bronze_dark : source_color = vec3(0.26, 0.17, 0.085);
uniform vec3 bronze_mid : source_color = vec3(0.42, 0.29, 0.14);
uniform vec3 worn_bright : source_color = vec3(0.74, 0.56, 0.29);
uniform vec3 soot_color : source_color = vec3(0.035, 0.03, 0.025);
uniform float rim_y = 0.68;
uniform float ring_a = 0.30;
uniform float ring_b = 0.52;
varying vec3 v_pos;
void vertex() {
	v_pos = VERTEX;
}
void fragment() {
	vec3 p = v_pos;
	float n_big = texture(noise_tex, p.xy * 0.37 + p.z * 0.2).r;
	float n_fine = texture(noise_tex, p.zy * 1.45 + p.x * 0.7).r;
	float n = n_big * 0.62 + n_fine * 0.38;
	vec3 base = mix(bronze_dark, bronze_mid, smoothstep(0.28, 0.82, n));
	base *= mix(0.74, 1.12, n_big);
	// worn bright metal on the rim and the two ring bands (uneven, broken by noise)
	float rim = smoothstep(rim_y - 0.05, rim_y + 0.025, p.y);
	float ring1 = 1.0 - smoothstep(0.016, 0.042, abs(p.y - ring_a));
	float ring2 = 1.0 - smoothstep(0.016, 0.042, abs(p.y - ring_b));
	float wear = clamp(rim * 0.95 + ring1 * 0.8 + ring2 * 0.85, 0.0, 1.0);
	wear = clamp(wear * (0.6 + 0.6 * n_fine), 0.0, 0.92);
	base = mix(base, worn_bright, wear);
	// soot on the pot belly, strongest low and mottled into the bronze
	float belly = smoothstep(0.12, 0.3, p.y) * (1.0 - smoothstep(0.44, 0.64, p.y));
	float soot_mask = smoothstep(0.32, 0.72, n * 0.7 + (0.6 - p.y) * 0.55);
	float soot = clamp(belly * soot_mask * 1.3, 0.0, 0.92) * (1.0 - wear * 0.7);
	base = mix(base, soot_color, soot);
	// verdigris patina folded into the surface (soft grey-green multiply)
	vec3 vg = texture(verdigris_tex, p.xy * 0.7 + p.z * 0.37).rgb;
	base *= vg;
	ALBEDO = base;
	ROUGHNESS = clamp(mix(0.66, 0.3, wear) + soot * 0.32, 0.2, 1.0);
	METALLIC = mix(0.76, 0.92, wear) * (1.0 - soot * 0.75);
	NORMAL_MAP = texture(normal_tex, UV * 2.5).rgb;
	NORMAL_MAP_DEPTH = normal_depth;
}
"""
## Warm amber-brown brew in the pot: a smooth glossy liquid (roughness ~0.15) with a mostly
## even colour and a soft large-scale swirl, a few (about 6-12) small bubbles on very
## sparse domain-warped cells and some foam broken up along the rim (never a dense repeating
## pattern). Activity (0..1, baked from the furnace heat) speeds the swirl and bubbles up
## and brightens them while refining. A low warm EMISSION keeps it readable at night.
## Local disc coords: v_xz in -0.5..0.5.
const BREW_SHADER := """shader_type spatial;
render_mode diffuse_burley;
uniform sampler2D noise_tex : filter_linear_mipmap;
uniform float activity = 0.0;
uniform vec3 deep_color : source_color = vec3(0.20, 0.105, 0.035);
uniform vec3 brew_color : source_color = vec3(0.40, 0.235, 0.075);
uniform vec3 bubble_color : source_color = vec3(0.62, 0.41, 0.15);
uniform vec3 foam_color : source_color = vec3(0.78, 0.58, 0.26);
varying vec2 v_xz;
void vertex() {
	v_xz = VERTEX.xz;
}
float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453123);
}
vec2 hash2(vec2 p) {
	return fract(sin(vec2(dot(p, vec2(127.1, 311.7)), dot(p, vec2(269.5, 183.3)))) * 43758.5453);
}
// Sparse small bubbles: most cells are empty, the cell grid is warped a little so they do
// not line up, each bubble has its own size, squash and slow life, and the ring is soft.
vec2 bubbles(vec2 uv, float seed) {
	vec2 w = vec2(
		texture(noise_tex, uv * 0.23 + vec2(seed, 0.11)).r,
		texture(noise_tex, uv * 0.27 + vec2(0.23, seed + 0.5)).r) - 0.5;
	vec2 g = uv + w * 0.45 + seed;
	vec2 c = floor(g);
	vec2 f = fract(g);
	float h = hash(c * 1.7 + 3.1 + seed);
	float present = step(0.36, hash(c + 9.3 + seed));
	vec2 pos = 0.24 + 0.52 * hash2(c + seed * 1.3 + 4.7);
	float life = fract(TIME * (0.05 + 0.09 * activity) * (0.6 + 0.8 * h) + h * 7.0);
	float rad = (0.06 + 0.1 * h) * smoothstep(0.0, 0.3, life) * (1.0 - smoothstep(0.6, 1.0, life));
	vec2 dvec = (f - pos) * vec2(1.0, 0.85 + 0.3 * h);
	float d = length(dvec);
	float body = (1.0 - smoothstep(rad * 0.75, rad, d)) * present * smoothstep(0.0, 0.08, life);
	float ring = smoothstep(rad * 0.45, rad * 0.9, d) * body;
	return vec2(body, ring);
}
void fragment() {
	vec2 p = v_xz / 0.5;
	float r = length(p);
	vec2 flow = vec2(TIME * 0.008, -TIME * 0.006);
	// soft large-scale swirl only: low-frequency warped noise, no fine pattern
	vec2 warp = vec2(
		texture(noise_tex, v_xz * 0.55 + flow).r,
		texture(noise_tex, v_xz * 0.55 - flow + vec2(0.4, 0.2)).r) - 0.5;
	float swirl = texture(noise_tex, v_xz * 0.75 + warp * 0.35 + flow).r;
	float swirl2 = texture(noise_tex, v_xz * 1.05 - warp * 0.3 - flow * 1.4).r;
	float body_mix = swirl * 0.62 + swirl2 * 0.38;
	// mostly even amber-brown liquid with one broad, slow, low-contrast swirl
	vec3 col = mix(deep_color, brew_color, smoothstep(0.2, 0.8, body_mix));
	col *= 0.94 + 0.12 * smoothstep(0.25, 0.75, swirl2);
	// a few small bubbles
	vec2 b1 = bubbles(p * 2.4, 0.0);
	col = mix(col, bubble_color, b1.y * (0.3 + 0.28 * activity));
	col += bubble_color * b1.x * (0.1 + 0.16 * activity);
	// foam broken up along the rim
	float foam_band = smoothstep(0.8, 0.99, r + (body_mix - 0.5) * 0.14);
	float foam_tex = texture(noise_tex, v_xz * 1.6 + warp * 0.5).r;
	float foam = foam_band * smoothstep(0.2, 0.8, foam_tex);
	col = mix(col, foam_color, foam * 0.55);
	float edge = 1.0 - smoothstep(0.88, 1.0, r);
	col *= mix(0.8, 1.0, edge);
	ALBEDO = col;
	ROUGHNESS = 0.15 + 0.03 * swirl;
	METALLIC = 0.0;
	SPECULAR = 0.65;
	EMISSION = col * (0.12 + 0.22 * activity);
}
"""
static var _bronze_mat: ShaderMaterial
static var _chunk_mesh: ArrayMesh
static var _verdigris_tex: Texture2D
static var _ash_tex: Texture2D
static var _ember_tex: Texture2D
static var _noise_tex: Texture2D
static var _puff_tex: Texture2D
static var _flame_tex: Texture2D
static var _shader_cache: Dictionary = {}
static var _tex_cache: Dictionary = {}
var mouth_mat: StandardMaterial3D
var ash_mat: StandardMaterial3D
var _light: OmniLight3D
var _ember_mat: ShaderMaterial
var _flames: CPUParticles3D
var _brew_mat: ShaderMaterial
var _smoke: CPUParticles3D
var _sparks: CPUParticles3D
var _steam: CPUParticles3D
var _heat := 0.4
var model_path := CAULDRON_PATH

func _ready() -> void:
	add_to_group("furnace")
	mouth_mat = _ember_material()
	if _build_cauldron():
		_build_hearth()
		_build_fire()
		_build_brew()
		_build_flames()
	else:
		_build_fallback()
	_light = OmniLight3D.new()
	_light.name = "FireLight"
	_light.position = Vector3(0, 1.1, -0.7)
	_light.light_color = Color(1.0, 0.55, 0.28)
	_light.omni_range = 5.5
	_light.light_energy = 0.5
	_light.shadow_enabled = false
	add_child(_light)
	var col := CollisionShape3D.new()
	col.name = "Collider"
	var shape := CylinderShape3D.new()
	shape.radius = 0.6
	shape.height = 1.5
	col.shape = shape
	col.position = Vector3(0, 0.75, 0)
	add_child(col)
	set_heat(_heat)

## v 0..1: how hard the fire is working right now. Drives only this furnace's own
## materials, emitters and light (never a shared material).
func set_heat(v: float) -> void:
	v = clampf(v, 0.0, 1.0)
	_heat = v
	if mouth_mat:
		mouth_mat.emission_energy_multiplier = 0.7 + v * 3.2
	if ash_mat:
		ash_mat.emission_energy_multiplier = 0.2 + v * 2.2
	if _ember_mat:
		_ember_mat.set_shader_parameter("energy", 0.45 + v * 2.4)
	if _flames:
		_flames.color = Color(1.0, 1.0, 1.0, clampf(0.32 + 0.68 * v, 0.0, 1.0))
		_flames.speed_scale = 0.82 + 0.4 * v
	if _brew_mat:
		_brew_mat.set_shader_parameter("activity", brew_activity(v))
	if _smoke:
		_smoke.color = Color(1.0, 1.0, 1.0, clampf(0.35 + 0.65 * v, 0.0, 1.0))
		_smoke.speed_scale = 0.85 + 0.35 * v
	if _sparks:
		_sparks.color = Color(1.0, 1.0, 1.0, clampf(0.25 + 0.75 * v, 0.0, 1.0))
		_sparks.speed_scale = 0.8 + 0.5 * v
	if _steam:
		_steam.color = Color(0.8, 0.83, 0.88, clampf(0.3 + 0.7 * brew_activity(v), 0.0, 1.0))
		_steam.speed_scale = 0.8 + 0.45 * brew_activity(v)
	if _light:
		_light.light_energy = 0.4 + v * 1.4

## How strongly the brew simmers at heat v: the idle fire (0.12) is 0, refining (0.36+)
## wakes it up, a hot fire (0.73+) is 1.
static func brew_activity(v: float) -> float:
	return clampf((v - 0.18) / 0.55, 0.0, 1.0)

## Places the bronze cauldron model on the hearth; false when it cannot be loaded.
func _build_cauldron() -> bool:
	if model_path == "" or not ResourceLoader.exists(model_path):
		return false
	var scene := load(model_path) as PackedScene
	if scene == null:
		return false
	var cauldron := scene.instantiate() as Node3D
	if cauldron == null:
		return false
	cauldron.name = "Cauldron"
	cauldron.scale = Vector3.ONE * CAULDRON_SCALE
	cauldron.position = Vector3(0, CAULDRON_Y, 0)
	add_child(cauldron)
	_bronze(cauldron)
	return true

## Ring of uneven, bevelled hearth stones around the ash bed, a few of them set apart with
## grass tufts growing in the gaps. The material is the library stone scan with per-vertex
## colour: charred dark near the fire, fading out to stone at the outer rim.
func _build_hearth() -> void:
	var stone := (Materials.get_material("stone", STONE_TINT, true, 1.0) as BaseMaterial3D).duplicate() as BaseMaterial3D
	stone.vertex_color_use_as_albedo = true
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 9107
	var tops := PackedFloat32Array()
	var gaps: Array = []
	for i in STONES:
		var a0 := TAU * float(i) / float(STONES)
		var a1 := TAU * float(i + 1) / float(STONES)
		var g0 := rng.randf_range(0.006, 0.016)
		var g1 := rng.randf_range(0.006, 0.016)
		var wide := rng.randf() < 0.34
		if wide:
			var extra := rng.randf_range(0.032, 0.055)
			if rng.randf() < 0.5:
				g0 += extra
			else:
				g1 += extra
		var gap0 := a0 + g0
		var gap1 := a1 - g1
		var top := HEARTH_TOP + rng.randf_range(-0.065, 0.055)
		var r_in := HEARTH_IN + rng.randf_range(-0.025, 0.03)
		var r_out := HEARTH_OUT + rng.randf_range(-0.045, 0.03)
		var tint := rng.randf_range(0.74, 1.0)
		_add_ring_stone(st, gap0, gap1, r_in, r_out, top, 0.035, tint, rng)
		tops.append(top)
		gaps.append({"a0": a0, "a1": a1, "g0": g0, "g1": g1, "top": top})
	var mi := MeshInstance3D.new()
	mi.name = "Hearth"
	mi.mesh = st.commit()
	mi.material_override = stone
	mi.set_meta("stone_tops", tops)
	mi.set_meta("gaps", gaps)
	add_child(mi)
	_build_tufts(rng, gaps)

## One wedge stone: an arc prism with a bevelled top, slightly uneven along the arc.
func _add_ring_stone(st: SurfaceTool, a0: float, a1: float, r_in: float, r_out: float, top: float, bev: float, tint: float, rng: RandomNumberGenerator) -> void:
	var profile := [
		Vector2(r_in, 0.0), Vector2(r_out, 0.0), Vector2(r_out, top - bev),
		Vector2(r_out - bev, top), Vector2(r_in + bev, top), Vector2(r_in, top - bev),
	]
	var segs := 3
	var slices: Array[Array] = []
	var center := Vector3.ZERO
	var count := 0
	for s in segs + 1:
		var a := lerpf(a0, a1, float(s) / float(segs))
		var wob := rng.randf_range(-0.022, 0.022) if (s > 0 and s < segs) else 0.0
		var ring: Array[Vector3] = []
		for k in profile.size():
			var p: Vector2 = profile[k]
			var rr: float = p.x + wob
			ring.append(Vector3(cos(a) * rr, p.y, sin(a) * rr))
			center += ring[k]
			count += 1
		slices.append(ring)
	center /= float(count)
	# side faces around the profile, along the arc
	for s in segs:
		for k in profile.size():
			var k2 := (k + 1) % profile.size()
			_tri(st, slices[s][k], slices[s][k2], slices[s + 1][k2], tint, center)
			_tri(st, slices[s][k], slices[s + 1][k2], slices[s + 1][k], tint, center)
	# end caps (the seams between neighbouring stones)
	for end in [0, segs]:
		var ring2: Array = slices[end]
		for k in ring2.size():
			var k2 := (k + 1) % ring2.size()
			_tri(st, center, ring2[k], ring2[k2], tint, center)

## One outward-facing triangle whose vertices carry the soot-faded stone colour.
func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, tint: float, center: Vector3) -> void:
	var face := (c - a).cross(b - a)
	if face.length_squared() < 1e-10:
		return
	if face.dot((a + b + c) / 3.0 - center) < 0.0:
		var t := b
		b = c
		c = t
		face = -face
	var n := face.normalized()
	for p in [a, b, c]:
		st.set_normal(n)
		st.set_color(_stone_colour(p, tint))
		st.add_vertex(p)

func _stone_colour(p: Vector3, tint: float) -> Color:
	var r := Vector2(p.x, p.z).length()
	var soot := smoothstep(HEARTH_IN - 0.02, HEARTH_OUT - 0.08, r)
	var v := lerpf(0.26, 1.0, soot) * tint
	return Color(v, v * 0.97, v * 0.93)

## Small grass tufts in the wider gaps between hearth stones (one merged mesh, one draw call).
func _build_tufts(rng: RandomNumberGenerator, gaps: Array) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var points := PackedVector3Array()
	for g in gaps:
		var d: Dictionary = g
		var centre := (float(d.a0) + float(d.a1)) * 0.5
		var gap_w := float(d.g0) + float(d.g1)
		if gap_w < 0.045:
			continue
		var r := rng.randf_range(0.63, 0.72)
		var base := Vector3(cos(centre) * r, 0.02, sin(centre) * r)
		points.append(base)
		var blades := 5
		for b in blades:
			var ang := rng.randf_range(0.0, TAU)
			var side := Vector3(cos(ang), 0.0, sin(ang))
			var lean := side * rng.randf_range(0.03, 0.09)
			var h := rng.randf_range(0.11, 0.2)
			var w := rng.randf_range(0.009, 0.015)
			var off := side * rng.randf_range(-0.03, 0.03)
			var root := base + off
			var mid := root + Vector3.UP * (h * 0.55) + lean * 0.45
			var tip := root + Vector3.UP * h + lean
			var col0 := Color(0.14, 0.21, 0.08)
			var col1 := Color(0.36, 0.48, 0.2) * rng.randf_range(0.85, 1.08)
			var perp := Vector3(-side.z, 0.0, side.x) * w
			_tuft_tri(st, root - perp, root + perp, mid + perp * 0.6, col1, col0)
			_tuft_tri(st, root - perp, mid + perp * 0.6, mid - perp * 0.6, col1, col0)
			_tuft_tri(st, mid - perp * 0.6, mid + perp * 0.6, tip, col1, col1)
	if points.is_empty():
		return
	var mi := MeshInstance3D.new()
	mi.name = "Tufts"
	mi.mesh = st.commit()
	var gm := StandardMaterial3D.new()
	gm.resource_name = "furnace_tuft"
	gm.albedo_color = Color(1, 1, 1)
	gm.vertex_color_use_as_albedo = true
	gm.vertex_color_is_srgb = true
	gm.roughness = 0.95
	gm.metallic = 0.0
	gm.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = gm
	mi.set_meta("tuft_points", points)
	add_child(mi)

func _tuft_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, top_col: Color, base_col: Color) -> void:
	var n := (c - a).cross(b - a).normalized()
	if n.length_squared() < 0.0001:
		return
	# dark at the root, greener toward the tip
	var cols := [base_col, base_col, top_col]
	var i := 0
	for p in [a, b, c]:
		st.set_normal(n)
		st.set_color(cols[i])
		st.add_vertex(p)
		i += 1

## The fire under the pot: dark ash bed with glowing cracks and charcoal lumps. The flame
## tongues, smoke and sparks are built by _build_flames; mouth_mat and set_heat drive glow.
func _build_fire() -> void:
	ash_mat = StandardMaterial3D.new()
	ash_mat.resource_name = "furnace_ash"
	ash_mat.albedo_color = Color(0.13, 0.115, 0.1)
	ash_mat.albedo_texture = _ash_texture()
	ash_mat.roughness = 1.0
	ash_mat.metallic = 0.0
	ash_mat.uv1_triplanar = true
	ash_mat.uv1_scale = Vector3.ONE / 0.35
	ash_mat.emission_enabled = true
	ash_mat.emission = Color(1.0, 0.36, 0.09)
	ash_mat.emission_texture = _ember_texture()
	ash_mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
	ash_mat.emission_energy_multiplier = 0.5
	var ash := MeshInstance3D.new()
	ash.name = "AshBed"
	var disc := CylinderMesh.new()
	disc.top_radius = 0.58
	disc.bottom_radius = 0.58
	disc.height = 0.11
	disc.radial_segments = 20
	disc.rings = 1
	ash.mesh = disc
	ash.position = Vector3(0, 0.11, 0)  # top at ASH_TOP
	ash.material_override = ash_mat
	ash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ash)
	# small irregular charcoal chunks clustered under the pot (one shared MultiMesh)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _ember_chunk_mesh()
	mm.instance_count = EMBER_COUNT
	var rng := RandomNumberGenerator.new()
	rng.seed = 3309
	var points := PackedVector3Array()
	for i in EMBER_COUNT:
		var a := TAU * (float(i) + rng.randf_range(-0.3, 0.3)) / float(EMBER_COUNT)
		var r := rng.randf_range(0.13, 0.42)
		var s := rng.randf_range(0.08, 0.145)
		var basis := Basis(Vector3.UP, rng.randf() * TAU) * Basis.from_scale(Vector3(s * rng.randf_range(0.75, 1.2), s * rng.randf_range(0.5, 0.85), s * rng.randf_range(0.75, 1.15)))
		var pos := Vector3(cos(a) * r, ASH_TOP + s * 0.16, sin(a) * r)
		mm.set_instance_transform(i, Transform3D(basis, pos))
		points.append(pos)
	var embers := MultiMeshInstance3D.new()
	embers.name = "Embers"
	embers.multimesh = mm
	embers.set_meta("ember_points", points)
	_ember_mat = _ember_material_instance()
	embers.material_override = _ember_mat
	embers.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	embers.visibility_range_end = 55.0
	add_child(embers)
	_build_smoke()
	_build_sparks()

## 5-7 overlapping billboard flame tongues around the pot's foot (CPUParticles3D ring
## emitter, additive-free MIX so the deep orange holds in daylight). Each tongue is a wide
## soft-edged teardrop (procedural ImageTexture: alpha feathers at the sides and tip, deep
## orange/red outer, yellow only in the lower core) that rises from the ash ring, swells,
## sways and fades out at the top by the pot belly; the overlapping ring reads as one fire
## body under the belly.
func _build_flames() -> void:
	_flames = CPUParticles3D.new()
	_flames.name = "Flames"
	_flames.position = Vector3(0, ASH_TOP + 0.32, 0)
	_flames.amount = 7
	_flames.lifetime = 0.9
	_flames.preprocess = 0.9
	_flames.local_coords = false
	_flames.color = Color(1.0, 1.0, 1.0, 0.6)
	_flames.speed_scale = 1.0
	_flames.randomness = 0.6
	_flames.emission_shape = CPUParticles3D.EMISSION_SHAPE_RING
	_flames.emission_ring_axis = Vector3.UP
	_flames.emission_ring_height = 0.03
	_flames.emission_ring_radius = 0.4
	_flames.emission_ring_inner_radius = 0.32
	_flames.direction = Vector3.UP
	_flames.spread = 10.0
	_flames.gravity = Vector3(0.0, 0.18, 0.0)
	_flames.initial_velocity_min = 0.06
	_flames.initial_velocity_max = 0.2
	_flames.scale_amount_min = 0.85
	_flames.scale_amount_max = 1.15
	_flames.scale_amount_curve = _flame_curve()
	_flames.angle_min = -10.0
	_flames.angle_max = 10.0
	_flames.angular_velocity_min = -10.0
	_flames.angular_velocity_max = 10.0
	var ramp := Gradient.new()
	ramp.set_color(0, Color(1.0, 0.96, 0.9, 0.95))
	ramp.add_point(0.35, Color(1.0, 0.92, 0.82, 0.9))
	ramp.add_point(0.72, Color(0.82, 0.5, 0.35, 0.6))
	ramp.set_color(ramp.get_point_count() - 1, Color(0.45, 0.16, 0.08, 0.0))
	ramp.set_offset(0, 0.0)
	ramp.set_offset(0.35, 0.35)
	ramp.set_offset(0.72, 0.72)
	ramp.set_offset(ramp.get_point_count() - 1, 1.0)
	_flames.color_ramp = ramp
	var quad := QuadMesh.new()
	quad.size = Vector2(0.46, 0.82)
	quad.material = _particle_material(_flame_texture())
	_flames.mesh = quad
	_flames.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_flames.visibility_range_end = FLAME_CUTOFF
	add_child(_flames)

## Tongue life curve: emerges small, swells while it rises, narrows and dies at the top.
func _flame_curve() -> Curve:
	var c := Curve.new()
	c.min_value = 0.0
	c.max_value = 1.8
	c.add_point(Vector2(0.0, 0.52))
	c.add_point(Vector2(0.28, 1.0))
	c.add_point(Vector2(1.0, 0.6))
	return c

## Thin smoke rising around the pot from the fire ring (few soft dark puffs, alpha mix).
func _build_smoke() -> void:
	_smoke = CPUParticles3D.new()
	_smoke.name = "Smoke"
	_smoke.position = Vector3(0, 0.26, 0)
	_smoke.amount = 8
	_smoke.lifetime = 2.4
	_smoke.preprocess = 1.8
	_smoke.local_coords = false
	_smoke.color = Color(1.0, 1.0, 1.0, 0.75)
	_smoke.speed_scale = 1.0
	_smoke.emission_shape = CPUParticles3D.EMISSION_SHAPE_RING
	_smoke.emission_ring_axis = Vector3.UP
	_smoke.emission_ring_height = 0.04
	_smoke.emission_ring_radius = 0.46
	_smoke.emission_ring_inner_radius = 0.34
	_smoke.direction = Vector3.UP
	_smoke.spread = 12.0
	_smoke.gravity = Vector3(0.22, 0.2, 0.06)
	_smoke.initial_velocity_min = 0.32
	_smoke.initial_velocity_max = 0.58
	_smoke.scale_amount_min = 0.13
	_smoke.scale_amount_max = 0.22
	_smoke.scale_amount_curve = _grow_curve(0.7, 2.0)
	_smoke.angle_min = 0.0
	_smoke.angle_max = 360.0
	_smoke.angular_velocity_min = -12.0
	_smoke.angular_velocity_max = 12.0
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.34, 0.31, 0.28, 0.0))
	ramp.add_point(0.2, Color(0.34, 0.31, 0.28, 0.3))
	ramp.add_point(0.68, Color(0.3, 0.28, 0.26, 0.15))
	ramp.set_color(ramp.get_point_count() - 1, Color(0.28, 0.26, 0.25, 0.0))
	ramp.set_offset(0, 0.0)
	ramp.set_offset(0.2, 0.2)
	ramp.set_offset(0.68, 0.68)
	ramp.set_offset(ramp.get_point_count() - 1, 1.0)
	_smoke.color_ramp = ramp
	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	quad.material = _particle_material(_keyed_texture(SMOKE_TEXTURE))
	_smoke.mesh = quad
	_smoke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_smoke.visibility_range_end = SMOKE_CUTOFF
	add_child(_smoke)

## A few sparks popping off the embers, rising and cooling to red.
func _build_sparks() -> void:
	_sparks = CPUParticles3D.new()
	_sparks.name = "Sparks"
	_sparks.position = Vector3(0, ASH_TOP + 0.02, 0)
	_sparks.amount = 7
	_sparks.lifetime = 1.0
	_sparks.preprocess = 0.7
	_sparks.local_coords = false
	_sparks.color = Color(1.0, 1.0, 1.0, 0.7)
	_sparks.speed_scale = 1.0
	_sparks.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_sparks.emission_box_extents = Vector3(0.34, 0.02, 0.34)
	_sparks.direction = Vector3.UP
	_sparks.spread = 22.0
	_sparks.gravity = Vector3(0, -0.35, 0)
	_sparks.initial_velocity_min = 0.8
	_sparks.initial_velocity_max = 1.9
	_sparks.scale_amount_min = 0.035
	_sparks.scale_amount_max = 0.07
	_sparks.angle_min = 0.0
	_sparks.angle_max = 360.0
	_sparks.angular_velocity_min = -160.0
	_sparks.angular_velocity_max = 160.0
	var ramp := Gradient.new()
	ramp.set_color(0, Color(1.0, 0.86, 0.5, 1.0))
	ramp.add_point(0.45, Color(1.0, 0.52, 0.16, 0.95))
	ramp.set_color(ramp.get_point_count() - 1, Color(0.55, 0.14, 0.03, 0.0))
	ramp.set_offset(0, 0.0)
	ramp.set_offset(0.45, 0.45)
	ramp.set_offset(ramp.get_point_count() - 1, 1.0)
	_sparks.color_ramp = ramp
	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	quad.material = _particle_material(_keyed_texture(SPARK_TEXTURE))
	_sparks.mesh = quad
	_sparks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_sparks.visibility_range_end = SPARK_CUTOFF
	add_child(_sparks)

## Dark simmering brew filling the pot opening: a shaded disc with slow bubble rings.
func _build_brew() -> void:
	_brew_mat = ShaderMaterial.new()
	_brew_mat.resource_name = "furnace_brew"
	_brew_mat.shader = _shader("brew", BREW_SHADER)
	_brew_mat.set_shader_parameter("noise_tex", _noise_texture())
	_brew_mat.set_shader_parameter("activity", brew_activity(_heat))
	_brew_mat.set_shader_parameter("deep_color", Color(0.20, 0.105, 0.035))
	_brew_mat.set_shader_parameter("brew_color", Color(0.40, 0.235, 0.075))
	_brew_mat.set_shader_parameter("bubble_color", Color(0.62, 0.41, 0.15))
	_brew_mat.set_shader_parameter("foam_color", Color(0.78, 0.58, 0.26))
	var disc := CylinderMesh.new()
	disc.top_radius = BREW_RADIUS
	disc.bottom_radius = BREW_RADIUS
	disc.height = 0.03
	disc.radial_segments = 24
	disc.rings = 1
	var mi := MeshInstance3D.new()
	mi.name = "Brew"
	mi.mesh = disc
	mi.position = Vector3(0, BREW_Y, 0)
	mi.material_override = _brew_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = BREW_CUTOFF
	add_child(mi)
	_build_steam()

## Faint steam off the brew; stronger (denser and a bit faster) while refining.
func _build_steam() -> void:
	_steam = CPUParticles3D.new()
	_steam.name = "Steam"
	_steam.position = Vector3(0, BREW_Y + 0.03, 0)
	_steam.amount = 5
	_steam.lifetime = 3.6
	_steam.preprocess = 2.6
	_steam.local_coords = false
	_steam.color = Color(0.8, 0.83, 0.88, 0.5)
	_steam.speed_scale = 1.0
	_steam.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_steam.emission_box_extents = Vector3(0.34, 0.01, 0.34)
	_steam.direction = Vector3.UP
	_steam.spread = 10.0
	_steam.gravity = Vector3(0.05, 0.1, 0)
	_steam.initial_velocity_min = 0.08
	_steam.initial_velocity_max = 0.18
	_steam.scale_amount_min = 0.3
	_steam.scale_amount_max = 0.44
	_steam.scale_amount_curve = _grow_curve(0.95, 2.1)
	_steam.angle_min = 0.0
	_steam.angle_max = 360.0
	_steam.angular_velocity_min = -8.0
	_steam.angular_velocity_max = 8.0
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.78, 0.8, 0.84, 0.0))
	ramp.add_point(0.22, Color(0.78, 0.8, 0.84, 0.1))
	ramp.add_point(0.65, Color(0.78, 0.8, 0.84, 0.065))
	ramp.set_color(ramp.get_point_count() - 1, Color(0.76, 0.78, 0.82, 0.0))
	ramp.set_offset(0, 0.0)
	ramp.set_offset(0.22, 0.22)
	ramp.set_offset(0.65, 0.65)
	ramp.set_offset(ramp.get_point_count() - 1, 1.0)
	_steam.color_ramp = ramp
	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	quad.material = _particle_material(_puff_texture())
	_steam.mesh = quad
	_steam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_steam.visibility_range_end = STEAM_CUTOFF
	add_child(_steam)

func _grow_curve(a: float, b: float) -> Curve:
	var c := Curve.new()
	c.min_value = 0.0
	c.max_value = 4.0
	c.add_point(Vector2(0.0, a))
	c.add_point(Vector2(1.0, b))
	return c

## Shared unshaded alpha-mix billboard material for smoke, sparks and steam (CC0 fx textures,
## keyed to white so the particle colour ramp decides the hue).
static func _particle_material(tex: Texture2D) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_MIX
	m.albedo_texture = tex
	m.albedo_color = Color.WHITE
	m.vertex_color_use_as_albedo = true
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	m.billboard_keep_scale = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	m.disable_receive_shadows = true
	return m

## Cast bronze shared by every furnace: darker uneven aged bronze, soot on the belly, worn
## bright rim and rings, verdigris in the creases, the rusty_metal_02 normal at low depth.
## Not heat-driven, so one shared instance is safe.
static func _bronze_material() -> ShaderMaterial:
	if _bronze_mat != null:
		return _bronze_mat
	var m := ShaderMaterial.new()
	m.resource_name = "furnace_bronze"
	m.shader = _shader("bronze", BRONZE_SHADER)
	m.set_shader_parameter("verdigris_tex", _verdigris_texture())
	m.set_shader_parameter("noise_tex", _noise_texture())
	var nor_p := RUST % ["nor_gl", "jpg"]
	if ResourceLoader.exists(nor_p):
		m.set_shader_parameter("normal_tex", load(nor_p))
		m.set_shader_parameter("normal_depth", 0.22)
	m.set_shader_parameter("bronze_dark", Color(0.26, 0.17, 0.085))
	m.set_shader_parameter("bronze_mid", Color(0.42, 0.29, 0.14))
	m.set_shader_parameter("worn_bright", Color(0.74, 0.56, 0.29))
	m.set_shader_parameter("soot_color", Color(0.035, 0.03, 0.025))
	m.set_shader_parameter("rim_y", 0.68)
	m.set_shader_parameter("ring_a", 0.3)
	m.set_shader_parameter("ring_b", 0.52)
	_bronze_mat = m
	return m

## Charcoal chunks: one lumpy low-poly rock mesh shared by every ember instance.
## Vertex colour red = heat: mostly low (dark charcoal) with hotter cracks and edges;
## the ember shader turns the heat into glowing veins (see EMBER_SHADER).
static func _ember_chunk_mesh() -> ArrayMesh:
	if _chunk_mesh != null:
		return _chunk_mesh
	var t := (1.0 + sqrt(5.0)) * 0.5
	var verts: Array[Vector3] = [
		Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0),
		Vector3(0, -1, t), Vector3(0, 1, t), Vector3(0, -1, -t), Vector3(0, 1, -t),
		Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1),
	]
	for i in verts.size():
		verts[i] = verts[i].normalized()
	var faces: Array = [
		[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11],
		[1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8],
		[3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9],
		[4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1],
	]
	var cache := {}
	var sub: Array = []
	for f in faces:
		var a: int = f[0]
		var b: int = f[1]
		var c: int = f[2]
		var ab := _mid(verts, cache, a, b)
		var bc := _mid(verts, cache, b, c)
		var ca := _mid(verts, cache, c, a)
		sub.append([a, ab, ca])
		sub.append([b, bc, ab])
		sub.append([c, ca, bc])
		sub.append([ab, bc, ca])
	var n := FastNoiseLite.new()
	n.seed = 6151
	n.frequency = 1.0
	n.fractal_octaves = 2
	var n1 := FastNoiseLite.new()
	n1.seed = 2207
	n1.frequency = 1.0
	n1.fractal_octaves = 2
	var n2 := FastNoiseLite.new()
	n2.seed = 9043
	n2.frequency = 1.0
	var rng := RandomNumberGenerator.new()
	rng.seed = 4409
	for i in verts.size():
		var v := verts[i]
		var r := 0.5 * (1.0 + 0.34 * n.get_noise_3dv(v * 1.7) + 0.1 * rng.randf_range(-1.0, 1.0))
		verts[i] = v * r
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for f in sub:
		var a: Vector3 = verts[f[0]]
		var b: Vector3 = verts[f[1]]
		var c: Vector3 = verts[f[2]]
		var face := (c - a).cross(b - a)
		if face.length_squared() < 1e-12:
			continue
		if face.dot((a + b + c) / 3.0) < 0.0:
			var tp := b
			b = c
			c = tp
			face = -face
		var nrm := face.normalized()
		for p in [a, b, c]:
			st.set_normal(nrm)
			st.set_color(Color(_ember_heat(p, n1, n2), 0.0, 0.0))
			st.add_vertex(p)
	_chunk_mesh = st.commit()
	return _chunk_mesh

static func _mid(verts: Array[Vector3], cache: Dictionary, a: int, b: int) -> int:
	var key := "%d_%d" % [mini(a, b), maxi(a, b)]
	if cache.has(key):
		return int(cache[key])
	var m := ((verts[a] + verts[b]) * 0.5).normalized()
	verts.append(m)
	var idx := verts.size() - 1
	cache[key] = idx
	return idx

## Heat at a chunk vertex: mostly low (dark char) with brighter cracks/edges.
static func _ember_heat(p: Vector3, n1: FastNoiseLite, n2: FastNoiseLite) -> float:
	var a := n1.get_noise_3dv(p * 2.8) * 0.5 + 0.5
	var b := n2.get_noise_3dv(p * 6.0) * 0.5 + 0.5
	var cracks := maxf(smoothstep(0.6, 0.82, a) * 0.9, smoothstep(0.7, 0.9, b) * 0.7)
	var base := 0.1 + 0.12 * b
	return clampf(maxf(base, cracks), 0.0, 1.0)

## Per-furnace ember shader material: the shader is shared, the material is not, so
## set_heat's `energy` on one furnace cannot touch another (AC-3).
func _ember_material_instance() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.resource_name = "furnace_ember"
	m.shader = _shader("ember", EMBER_SHADER)
	m.set_shader_parameter("energy", 0.5)
	m.set_shader_parameter("hot_color", Color(1.0, 0.38, 0.09))
	m.set_shader_parameter("char_color", Color(0.05, 0.045, 0.04))
	m.set_shader_parameter("ash_color", Color(0.17, 0.14, 0.115))
	return m

static func _ember_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.resource_name = "furnace_mouth"
	m.albedo_color = Color(0.24, 0.07, 0.025)
	m.roughness = 0.85
	m.emission_enabled = true
	m.emission = EMBER
	m.emission_energy_multiplier = 0.8
	return m

static func _shader(key: String, code: String) -> Shader:
	if not _shader_cache.has(key):
		var sh := Shader.new()
		sh.code = code
		_shader_cache[key] = sh
	return _shader_cache[key]

## Shared small noise textures (generated once, reused by every furnace).
## Verdigris: soft, low-contrast patina patches tucked into the low/creased areas.
static func _verdigris_texture() -> Texture2D:
	if _verdigris_tex != null:
		return _verdigris_tex
	var size := 128
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	var n1 := FastNoiseLite.new()
	n1.seed = 4411
	n1.frequency = 0.028
	n1.fractal_octaves = 3
	var n2 := FastNoiseLite.new()
	n2.seed = 8821
	n2.frequency = 0.045
	n2.fractal_octaves = 3
	for y in size:
		for x in size:
			var a := n1.get_noise_2d(float(x), float(y)) * 0.5 + 0.5
			var b := n2.get_noise_2d(float(x), float(y)) * 0.5 + 0.5
			var g := 0.84 + 0.16 * a
			var w := (1.0 - a) * 0.6 + b * 0.4
			var p := smoothstep(0.35, 0.75, w) * 0.3
			img.set_pixel(x, y, Color(g, g, g).lerp(Color(g * 0.72, g * 0.9, g * 0.84), p))
	_verdigris_tex = ImageTexture.create_from_image(img)
	return _verdigris_tex

static func _ash_texture() -> Texture2D:
	if _ash_tex != null:
		return _ash_tex
	var size := 64
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	var n := FastNoiseLite.new()
	n.seed = 5123
	n.frequency = 0.12
	n.fractal_octaves = 3
	for y in size:
		for x in size:
			var a := n.get_noise_2d(float(x), float(y)) * 0.5 + 0.5
			var g := 0.55 + 0.45 * a
			img.set_pixel(x, y, Color(g, g * 0.96, g * 0.9))
	_ash_tex = ImageTexture.create_from_image(img)
	return _ash_tex

static func _ember_texture() -> Texture2D:
	if _ember_tex != null:
		return _ember_tex
	var size := 64
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	var n := FastNoiseLite.new()
	n.seed = 7711
	n.frequency = 0.13
	n.fractal_octaves = 2
	for y in size:
		for x in size:
			var a := n.get_noise_2d(float(x), float(y)) * 0.5 + 0.5
			var hot := smoothstep(0.58, 0.82, a)
			img.set_pixel(x, y, Color(hot, hot * 0.72, hot * 0.5))
	_ember_tex = ImageTexture.create_from_image(img)
	return _ember_tex

## Tiling-ish grey noise (FastNoiseLite, mipmapped) for flame erosion, bronze and the brew.
static func _noise_texture() -> Texture2D:
	if _noise_tex != null:
		return _noise_tex
	var size := 128
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	var n := FastNoiseLite.new()
	n.seed = 3307
	n.frequency = 0.045
	n.fractal_octaves = 3
	for y in size:
		for x in size:
			var v := n.get_noise_2d(float(x), float(y)) * 0.5 + 0.5
			img.set_pixel(x, y, Color(v, v, v))
	img.generate_mipmaps()
	_noise_tex = ImageTexture.create_from_image(img)
	return _noise_tex

## CC0 fx texture (assets/items/fx) keyed to a white shape with alpha, so particle colours
## and the flame shader tint it. Opaque Kenney sheets get alpha from luminance.
static func _keyed_texture(path: String) -> Texture2D:
	if _tex_cache.has(path):
		return _tex_cache[path]
	var tex: Texture2D = null
	if ResourceLoader.exists(path):
		var res: Variant = load(path)
		if res is Texture2D:
			var img: Image = (res as Texture2D).get_image()
			if img != null:
				if img.is_compressed():
					img.decompress()
				img.convert(Image.FORMAT_RGBA8)
				_key_alpha_white(img)
				tex = ImageTexture.create_from_image(img)
	if tex == null:
		tex = _soft_texture()
	if tex is ImageTexture:
		tex.resource_name = path.get_file()
	_tex_cache[path] = tex
	return tex

static func _key_alpha_white(img: Image) -> void:
	var w := img.get_width()
	var h := img.get_height()
	if w <= 0 or h <= 0:
		return
	var data := img.get_data()
	var has_alpha := false
	for i in range(3, data.size(), 4):
		if data[i] < 250:
			has_alpha = true
			break
	for p in w * h:
		var o := p * 4
		var a := data[o + 3]
		if not has_alpha:
			var lum := maxi(data[o], maxi(data[o + 1], data[o + 2]))
			a = clampi(int((float(lum) - 6.0) * 1.08), 0, 255)
		data[o] = 255
		data[o + 1] = 255
		data[o + 2] = 255
		data[o + 3] = a
	img.set_data(w, h, false, Image.FORMAT_RGBA8, data)

## Soft radial white puff (GradientTexture2D, no ring): the CC0 circle_03.png is a hoop and
## read as floating white hoops, so steam uses this generated falloff instead.
static func _puff_texture() -> Texture2D:
	if _puff_tex != null:
		return _puff_tex
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.25, 0.6, 1.0])
	g.colors = PackedColorArray([
		Color(1, 1, 1, 0.72), Color(1, 1, 1, 0.4),
		Color(1, 1, 1, 0.12), Color(1, 1, 1, 0.0),
	])
	var t := GradientTexture2D.new()
	t.gradient = g
	t.width = 64
	t.height = 64
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(1.0, 0.5)
	t.resource_name = "furnace_puff"
	_puff_tex = t
	return _puff_tex

## Wide soft-edged flame tongue, generated once (128x192 RGBA, white-free colour): a
## teardrop that is broad at the base and narrows to a feathered tip, alpha fading at the
## sides and tip, deep orange/red outer with yellow only in the lower core. Wider and
## softer than the thin flame_05 droplet, and fully opaque in the core so tongues overlap.
static func _flame_texture() -> Texture2D:
	if _flame_tex != null:
		return _flame_tex
	var w := 128
	var h := 192
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		var v := 1.0 - float(y) / float(h - 1)  # 0 base (bottom row) .. 1 tip (top row)
		var half_w := 0.9 * pow(maxf(0.0, 1.0 - pow(v, 1.55)), 0.72)
		for x in w:
			var u := (float(x) + 0.5) / float(w) * 2.0 - 1.0
			var d := absf(u) / maxf(half_w, 0.001)
			var alpha := 0.0
			if d < 1.0:
				alpha = 1.0 - smoothstep(0.35, 1.0, d)
			alpha *= smoothstep(0.0, 0.07, v) * (1.0 - smoothstep(0.78, 1.0, v))
			if alpha <= 0.002:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
				continue
			var inner := 1.0 - smoothstep(0.0, 0.7, d)
			var low := 1.0 - smoothstep(0.15, 0.72, v)
			var core := inner * low
			var outer := Color(0.74, 0.13, 0.02).lerp(Color(1.0, 0.36, 0.05),
				smoothstep(0.0, 0.4, v) * (1.0 - 0.55 * smoothstep(0.55, 1.0, v)))
			var col := outer.lerp(Color(1.0, 0.72, 0.22), smoothstep(0.3, 0.85, core) * 0.9)
			img.set_pixel(x, y, Color(col.r, col.g, col.b, clampf(alpha, 0.0, 1.0)))
	var tex := ImageTexture.create_from_image(img)
	tex.resource_name = "furnace_flame_tongue"
	_flame_tex = tex
	return _flame_tex

## Fallback soft white disc when an fx texture is missing.
static func _soft_texture() -> Texture2D:
	var size := 32
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var d := Vector2(float(x) - 15.5, float(y) - 15.5).length() / 16.0
			var v := clampf(1.0 - d, 0.0, 1.0)
			v = v * v * (3.0 - 2.0 * v)
			img.set_pixel(x, y, Color(1, 1, 1, v))
	return ImageTexture.create_from_image(img)

## Bronze over the loaded model: every surface gets the shared cast-bronze material.
func _bronze(node: Node) -> void:
	for child in node.get_children():
		_bronze(child)
	if not (node is MeshInstance3D):
		return
	var mi := node as MeshInstance3D
	if mi.mesh == null:
		return
	for i in mi.mesh.get_surface_count():
		mi.set_surface_override_material(i, _bronze_material())

## Today's squat furnace, used when the cauldron model is missing.
func _build_fallback() -> void:
	var bronze := StandardMaterial3D.new()
	bronze.albedo_color = Color(0.32, 0.24, 0.15)
	bronze.metallic = 0.7
	bronze.roughness = 0.5
	var stone := StandardMaterial3D.new()
	stone.albedo_color = Color(0.42, 0.4, 0.36)
	stone.roughness = 0.9
	_part(_cyl(0.5, 0.58, 1.0), Vector3(0, 0.72, 0), bronze, "BronzeBody")
	_part(_cyl(0.6, 0.44, 0.22), Vector3(0, 1.3, 0), bronze, "BronzeRim")
	_part(_box(Vector3(1.0, 0.14, 1.0)), Vector3(0, 0.07, 0), stone, "StonePlinth")
	_part(_box(Vector3(0.3, 0.22, 0.1)), Vector3(0, 0.62, -0.5), mouth_mat, "Mouth")

func _part(mesh: Mesh, pos: Vector3, mat: Material, node_name := "") -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	if node_name != "":
		mi.name = node_name
	mi.mesh = mesh
	mi.position = pos
	mi.material_override = mat
	add_child(mi)
	return mi

func _cyl(rt: float, rb: float, h: float) -> CylinderMesh:
	var c := CylinderMesh.new()
	c.top_radius = rt
	c.bottom_radius = rb
	c.height = h
	c.radial_segments = 12
	c.rings = 1
	return c

func _box(size: Vector3) -> BoxMesh:
	var b := BoxMesh.new()
	b.size = size
	return b
