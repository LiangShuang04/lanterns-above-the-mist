class_name WaypointBeacon
extends Node3D
## A spirit-light pillar standing at MapData.waypoint: a tall soft jade column (CylinderMesh,
## unshaded additive shader) with rising motes, a rune ring turning at its foot and a glowing
## circle on the ground. It fades out as the player comes within FADE_FROM metres and clears
## the waypoint once they stand within CLEAR_AT of it. Created by MapUI.install; hidden while
## there is no waypoint.

const HEIGHT := 12.0                # metres of light
const RADIUS := 0.42
const FADE_FROM := 4.0              # the pillar starts fading inside this radius
const CLEAR_AT := 2.0               # standing here clears the waypoint
const JADE := Color(0.247, 0.91, 0.659)

const BEACON_GLSL := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_add;
uniform vec3 color : source_color = vec3(0.247, 0.91, 0.659);
uniform float height = 12.0;
uniform float time = 0.0;
uniform float fade = 1.0;
varying float v_v;
varying vec3 v_pos;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

void vertex() {
	v_v = POSITION.y / height + 0.5;   // 0 at the foot, 1 at the top
	v_pos = POSITION;
}

void fragment() {
	float v = v_v;
	float rim = 1.0 - abs(dot(normalize(NORMAL), normalize(VIEW)));
	float body = mix(0.30, 1.0, pow(rim, 1.4));   // soft, brighter at the silhouette
	float vf = smoothstep(0.0, 0.06, v) * (1.0 - smoothstep(0.5, 1.0, v));
	// rising motes: three sparse layers of sparks drifting upward
	float m = 0.0;
	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		vec2 g = vec2((v_pos.x + v_pos.z) * (1.3 + fi * 0.5) + fi * 7.0, v * (9.0 + fi * 5.0) - time * (0.30 + fi * 0.18));
		vec2 id = floor(g);
		vec2 f = fract(g);
		float h = hash21(id + fi * 17.0);
		if (h > 0.80) {
			vec2 c = vec2(hash21(id + 1.7 + fi), hash21(id + 3.1 + fi));
			float twinkle = 0.55 + 0.45 * sin(time * 5.0 + h * 43.0);
			m += smoothstep(0.10, 0.0, length(f - c)) * twinkle * (1.2 - fi * 0.3);
		}
	}
	// a soft ring of light climbing the column
	float ring = smoothstep(0.88, 1.0, sin((v * 5.0 - time * 0.55) * 6.28318) * 0.5 + 0.5);
	// the rune ring at the foot: eight notches turning slowly
	float rb = smoothstep(0.045, 0.075, v) * (1.0 - smoothstep(0.16, 0.19, v));
	float a = atan(v_pos.z, v_pos.x);
	float notches = step(0.45, fract(a * 1.27324 + time * 0.10));
	vec3 col = color * (body * vf * (0.55 + ring * 0.8 + m * 1.6) + rb * notches * 0.9) * fade;
	ALBEDO = col;
	ALPHA = 1.0;
}
"""

const RING_GLSL := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_add;
uniform vec3 color : source_color = vec3(0.247, 0.91, 0.659);
uniform float time = 0.0;
uniform float fade = 1.0;
void fragment() {
	float pulse = 0.6 + 0.4 * sin(time * 2.2);
	ALBEDO = color * (0.45 + 0.55 * pulse) * fade;
	ALPHA = 1.0;
}
"""

var data: MapData
var player: Node3D
var terrain: Terrain3D
var fade := 1.0              # 1 = full spirit light, 0 = the player stands on it
var _t := 0.0
var _column_mat: ShaderMaterial
var _ring_mat: ShaderMaterial

func setup(d: MapData, who: Node3D, terr: Terrain3D) -> void:
	data = d
	player = who
	terrain = terr
	name = "WaypointBeacon"
	var column := MeshInstance3D.new()
	column.name = "Column"
	var cyl := CylinderMesh.new()
	cyl.bottom_radius = RADIUS
	cyl.top_radius = RADIUS * 0.7
	cyl.height = HEIGHT
	cyl.radial_segments = 24
	column.mesh = cyl
	column.position.y = HEIGHT * 0.5
	column.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_column_mat = MapArt.shader(BEACON_GLSL)
	column.material_override = _column_mat
	add_child(column)
	var ring := MeshInstance3D.new()
	ring.name = "GroundRing"
	var torus := TorusMesh.new()
	torus.outer_radius = 1.178
	torus.inner_radius = 1.122
	torus.rings = 48
	torus.ring_segments = 8
	ring.mesh = torus
	ring.position.y = 0.06
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ring_mat = MapArt.shader(RING_GLSL)
	ring.material_override = _ring_mat
	add_child(ring)
	visible = false
	data.markers_changed.connect(_sync)
	_sync()

## Follows the waypoint: shown and planted on the terrain while it exists, hidden when it
## does not (the interface the tests and the rest of the game rely on).
func _sync() -> void:
	if data == null or data.waypoint == null:
		visible = false
		return
	visible = true
	var p: Vector2 = data.waypoint.pos
	var at := Vector3(p.x, 0.0, p.y)
	if terrain and terrain.data:
		at.y = terrain.data.get_height(at)
	global_position = at

func _process(delta: float) -> void:
	if not visible or data == null or data.waypoint == null:
		return
	_t += delta
	var p: Vector2 = data.waypoint.pos
	var dist := INF
	if is_instance_valid(player):
		dist = Vector2(player.global_position.x - p.x, player.global_position.z - p.y).length()
	fade = smoothstep(CLEAR_AT, FADE_FROM, dist)
	_column_mat.set_shader_parameter("time", _t)
	_column_mat.set_shader_parameter("fade", fade)
	_ring_mat.set_shader_parameter("time", _t)
	_ring_mat.set_shader_parameter("fade", fade)
	if dist < CLEAR_AT:
		data.clear_waypoint()