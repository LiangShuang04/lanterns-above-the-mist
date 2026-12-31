extends Node
## Quality that takes care of itself (upgrade 90): measure 90 frames after the start; under
## 45 fps step down once, in this order: render scale, screen-space bounce light, shadow
## detail, dust. Never goes back up.

var frames := 0
var elapsed := 0.0
var done := false

func _process(delta: float) -> void:
	if done:
		return
	var scene := get_tree().current_scene
	if scene == null:
		return
	frames += 1
	if frames <= 30:  # let loading settle
		return
	elapsed += delta
	if frames < 120:
		return
	done = true
	var fps := 90.0 / elapsed
	if fps >= 45.0:
		return
	var vp := get_viewport()
	vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR
	vp.scaling_3d_scale = 0.75
	var env := (scene.get_node_or_null("WorldEnvironment") as WorldEnvironment)
	if env:
		env.environment.ssil_enabled = false
		env.environment.ssao_detail = 0.0
		env.environment.volumetric_fog_length = 32.0
		env.environment.sdfgi_enabled = false
	RenderingServer.directional_shadow_atlas_set_size(2048, true)
	for p in scene.find_children("*", "GPUParticles3D", true, false):
		p.amount_ratio = 0.5
	print("Quality stepped down at %.0f fps" % fps)
