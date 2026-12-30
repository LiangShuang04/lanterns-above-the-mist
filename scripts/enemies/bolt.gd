class_name EnemyBolt
extends Node3D
## Visual-only projectile for data-driven enemy attacks. Damage is resolved by the
## enemy at the active-frame impact so headless tests stay deterministic.

var from := Vector3.ZERO
var to := Vector3.ZERO
var travel := 0.3
var arc_height := 0.35
var tint := Color(1.0, 0.72, 0.25)
var elapsed := 0.0

func _ready() -> void:
	var visual := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.14
	sphere.height = 0.28
	sphere.radial_segments = 8
	sphere.rings = 4
	visual.mesh = sphere
	var material := StandardMaterial3D.new()
	material.albedo_color = tint
	material.emission_enabled = true
	material.emission = tint
	material.emission_energy_multiplier = 2.2
	material.roughness = 0.4
	visual.material_override = material
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(visual)
	global_position = from

func _process(delta: float) -> void:
	elapsed += delta
	var t := clampf(elapsed / maxf(travel, 0.05), 0.0, 1.0)
	var point := from.lerp(to, t)
	point.y += sin(t * PI) * arc_height
	global_position = point
	if t >= 1.0:
		queue_free()
