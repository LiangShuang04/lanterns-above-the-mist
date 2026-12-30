class_name GraphicsOptions
extends Node
## Graphics quality presets (low / medium / high / ultra / auto = high) and explicit
## overrides from the settings menu. Handles what only the graphics layer knows:
## shadow atlas + shadow distance, sky radiance size + process mode, Scenery density,
## visibility ranges and peak rings, particle amounts, and keeps the explicit environment
## toggles (SSAO / SSIL / SDFGI / volumetric fog / TAA) alive across the day/night updates.
## ultra restores the original look exactly.

const PRESETS := {
	"low": {
		"shadow": "low", "sky": "low",
		"ssao": false, "ssil": false, "sdfgi": false, "volumetric_fog": false, "taa": false,
		"density": 0.35, "range": 0.45, "particles": 0.35, "peak_dist": 180.0,
	},
	"medium": {
		"shadow": "medium", "sky": "medium",
		"ssao": true, "ssil": true, "sdfgi": false, "volumetric_fog": true, "taa": true,
		"density": 0.6, "range": 0.65, "particles": 0.6, "peak_dist": 300.0,
	},
	"high": {
		"shadow": "high", "sky": "high",
		"ssao": true, "ssil": true, "sdfgi": true, "volumetric_fog": true, "taa": true,
		"density": 0.85, "range": 0.85, "particles": 0.85, "peak_dist": 1000.0,
	},
	"ultra": {
		"shadow": "ultra", "sky": "ultra",
		"ssao": true, "ssil": true, "sdfgi": true, "volumetric_fog": true, "taa": true,
		"density": 1.0, "range": 1.0, "particles": 1.0, "peak_dist": 1000.0,
	},
}

const SHADOW_LEVELS := {
	"low": {"atlas": 1024, "dist_scale": 0.4, "mode": DirectionalLight3D.SHADOW_ORTHOGONAL},
	"medium": {"atlas": 2048, "dist_scale": 0.65, "mode": DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS},
	"high": {"atlas": -1, "dist_scale": 1.0, "mode": -1},
	"ultra": {"atlas": -1, "dist_scale": 1.0, "mode": -1},
}

const SKY_LEVELS := {
	"low": {"radiance": Sky.RADIANCE_SIZE_64, "process": Sky.PROCESS_MODE_REALTIME},
	"medium": {"radiance": Sky.RADIANCE_SIZE_128, "process": Sky.PROCESS_MODE_INCREMENTAL},
	"high": {"radiance": Sky.RADIANCE_SIZE_256, "process": Sky.PROCESS_MODE_INCREMENTAL},
	"ultra": {"radiance": -1, "process": -1},
}

const RING_RADII := {
	"KarstNear": 126.0,
	"KarstMid": 190.0,
	"KarstFar": 336.0,
	"KarstHorizon": 540.0,
}
const FLOATING_RING_RADIUS := 185.0
const LEVELS := ["low", "medium", "high", "ultra"]
const MIN_VISIBILITY := 6.0

var preset := "ultra"
var shadow_atlas_size := 4096
var view_distance := 1.0
var render_scale := 1.0
var fsr := "off"
var vsync := false
var fullscreen := false
var fps_cap := 0
var last_options: Dictionary = {}

var _active := false
var _world: Node3D
var _viewport: Viewport
var _env: Environment
var _sun: DirectionalLight3D
var _moon: DirectionalLight3D

var _orig_atlas := 4096
var _orig_sun_dist := 70.0
var _orig_moon_dist := 40.0
var _orig_sun_mode := DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
var _orig_moon_mode := DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
var _orig_radiance := Sky.RADIANCE_SIZE_256
var _orig_process := Sky.PROCESS_MODE_INCREMENTAL

var _want_ssao := true
var _want_ssil := true
var _want_sdfgi := true
var _want_volumetric := true
var _want_taa := true

# [node, original visibility_range_end]
var _multimeshes: Array = []
# [node, original visible]
var _peaks: Array = []
# [node, original amount]
var _particles: Array = []
var _quality: Node = null
var _captured := false
var _refreshing := false
var _cur_range := 1.0
var _cur_density := 1.0
var _cur_peak_dist := 1000.0
var _cur_particles := 1.0

static func install(world: Node3D) -> Node:
	var g := GraphicsOptions.new()
	g.name = "GraphicsOptions"
	world.add_child(g)
	return g

func _ready() -> void:
	add_to_group("graphics_options")
	_capture()
	var tree := get_tree()
	if tree != null:
		tree.node_added.connect(_on_node_added)

func _on_node_added(n: Node) -> void:
	if _world == null or _refreshing:
		return
	if n is MultiMeshInstance3D or (n is GPUParticles3D and _is_graphics_particle(n)):
		if _world.is_ancestor_of(n):
			call_deferred("_refresh_and_reapply")

## Scenery or AmbientLife may be rebuilt at runtime: pick up their new nodes and re-apply the
## active preset to them, dropping references to freed nodes.
func _refresh_and_reapply() -> void:
	if _world == null or not is_instance_valid(_world):
		return
	_refreshing = true
	_refresh_tracked()
	_refreshing = false
	if _active:
		_apply_scenery(_cur_range, _cur_density, _cur_peak_dist)
		_apply_particles(_cur_particles)

func _capture() -> void:
	if _captured:
		_refresh_tracked()
		return
	_world = get_parent() as Node3D
	if _world == null:
		return
	_captured = true
	_viewport = get_viewport()
	var we := _world.get_node_or_null("WorldEnvironment") as WorldEnvironment
	_env = we.environment if we != null else null
	_sun = _world.get_node_or_null("Sun") as DirectionalLight3D
	_moon = _world.get_node_or_null("MoonLight") as DirectionalLight3D
	_orig_atlas = int(ProjectSettings.get_setting("rendering/lights_and_shadows/directional_shadow/size", 4096))
	shadow_atlas_size = _orig_atlas
	if _sun != null:
		_orig_sun_dist = _sun.directional_shadow_max_distance
		_orig_sun_mode = _sun.directional_shadow_mode
	if _moon != null:
		_orig_moon_dist = _moon.directional_shadow_max_distance
		_orig_moon_mode = _moon.directional_shadow_mode
	if _env != null and _env.sky != null:
		_orig_radiance = _env.sky.radiance_size
		_orig_process = _env.sky.process_mode
	for c in _world.get_children():
		var s = c.get_script()
		if s != null and String(s.resource_path).ends_with("quality.gd"):
			_quality = c
			break
	_refresh_tracked()

## Re-scans the current Scenery batches, peaks and world particles. Existing nodes keep their
## original (unscaled) values; newly added nodes are recorded with their current values.
func _refresh_tracked() -> void:
	if _world == null or not is_instance_valid(_world):
		return
	var old_mm := {}
	for e in _multimeshes:
		var node: Variant = e[0]
		if is_instance_valid(node) and not (node as Node).is_queued_for_deletion():
			old_mm[(node as Node).get_instance_id()] = e[1]
	var new_mm := []
	var old_peaks := {}
	for e in _peaks:
		var node: Variant = e[0]
		if is_instance_valid(node) and not (node as Node).is_queued_for_deletion():
			old_peaks[(node as Node).get_instance_id()] = [e[1], e[2]]
	var new_peaks := []
	var scenery := _world.get_node_or_null("Scenery")
	if scenery != null:
		for n in scenery.find_children("*", "MultiMeshInstance3D", true, false):
			var mmi := n as MultiMeshInstance3D
			if mmi != null and not mmi.is_queued_for_deletion() and _is_scenery_batch(mmi.name):
				var id := mmi.get_instance_id()
				new_mm.append([mmi, old_mm[id] if old_mm.has(id) else mmi.visibility_range_end])
		var peaks := scenery.get_node_or_null("Peaks")
		if peaks != null:
			for c in peaks.get_children():
				if c is MeshInstance3D and not c.is_queued_for_deletion() and RING_RADII.has(String(c.name)):
					var id := c.get_instance_id()
					if old_peaks.has(id):
						new_peaks.append([c, old_peaks[id][0], old_peaks[id][1]])
					else:
						new_peaks.append([c, c.visible, float(RING_RADII[String(c.name)])])
		var floating := scenery.get_node_or_null("FloatingPeaks")
		if floating != null:
			for c in floating.get_children():
				if c is MeshInstance3D and not c.is_queued_for_deletion():
					var id := c.get_instance_id()
					if old_peaks.has(id):
						new_peaks.append([c, old_peaks[id][0], old_peaks[id][1]])
					else:
						new_peaks.append([c, c.visible, FLOATING_RING_RADIUS])
	_multimeshes = new_mm
	_peaks = new_peaks

	var old_particles := {}
	for e in _particles:
		var node: Variant = e[0]
		if is_instance_valid(node) and not (node as Node).is_queued_for_deletion():
			old_particles[(node as Node).get_instance_id()] = e[1]
	var new_particles := []
	for p in _world.find_children("*", "GPUParticles3D", true, false):
		var gp := p as GPUParticles3D
		if gp != null and not gp.is_queued_for_deletion() and _is_graphics_particle(gp):
			var id := gp.get_instance_id()
			new_particles.append([gp, old_particles[id] if old_particles.has(id) else gp.amount])
	_particles = new_particles

## Only the graphics layer's own ambient effects (scenery, ambient life, weather, player dust)
## are scaled by the quality preset; gameplay VFX pools keep their authored amounts.
func _is_graphics_particle(n: Node) -> bool:
	var cur := n.get_parent()
	while cur != null and cur != _world:
		var cname := String(cur.name)
		if cname == "Scenery" or cname == "AmbientLife" or cname == "Weather":
			return true
		if cname == "Dust" and cur.get_parent() != null and String(cur.get_parent().name) == "Player":
			return true
		cur = cur.get_parent()
	return false

static func _is_scenery_batch(node_name: String) -> bool:
	var i := node_name.find("_")
	if i <= 0:
		return false
	var prefix := node_name.substr(0, i)
	return prefix == "Rim" or prefix == "Stalks" or prefix == "Rocks" or prefix == "Fronds" or prefix == "Tufts"

func apply_preset(preset_name: String, options: Dictionary = {}) -> void:
	if _world == null:
		_capture()
	var key: String = preset_name
	if key == "auto" or not PRESETS.has(key):
		key = "high"
	preset = key
	if options == null:
		options = {}
	last_options = options.duplicate()
	if _quality != null and is_instance_valid(_quality):
		_quality.set_process(false)
		_quality.set("done", true)
	var spec: Dictionary = PRESETS[key]

	var shadow_level := _str_opt(options, "shadows", String(spec["shadow"]), LEVELS)
	var sky_level := _str_opt(options, "sky_detail", String(spec["sky"]), LEVELS)
	_want_ssao = _bool_opt(options, "ssao", bool(spec["ssao"]))
	_want_ssil = _bool_opt(options, "ssil", bool(spec["ssil"]))
	_want_sdfgi = _bool_opt(options, "sdfgi", bool(spec["sdfgi"]))
	_want_volumetric = _bool_opt(options, "volumetric_fog", bool(spec["volumetric_fog"]))
	_want_taa = _bool_opt(options, "taa", bool(spec["taa"]))
	view_distance = _num_opt(options, "view_distance", 1.0, 0.5, 1.5)

	_cur_range = float(spec["range"])
	_cur_density = float(spec["density"])
	_cur_peak_dist = float(spec["peak_dist"])
	_cur_particles = float(spec["particles"])
	_refresh_tracked()
	_apply_window_and_viewport(options)
	_apply_shadows(shadow_level)
	_apply_sky(sky_level)
	_apply_scenery(_cur_range, _cur_density, _cur_peak_dist)
	_apply_particles(_cur_particles)
	_active = true
	_stick_environment()

func _process(_delta: float) -> void:
	if _active:
		_stick_environment()

func _apply_window_and_viewport(options: Dictionary) -> void:
	if _viewport != null:
		if options.has("render_scale") and _is_number(options["render_scale"]):
			render_scale = clampf(float(options["render_scale"]), 0.5, 1.0)
			_viewport.scaling_3d_scale = render_scale
		if options.has("fsr") and options["fsr"] is String:
			var mode: String = options["fsr"]
			if mode == "off":
				fsr = mode
				_viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
			elif mode == "fsr1":
				fsr = mode
				_viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR
			elif mode == "fsr2":
				fsr = mode
				_viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
	if options.has("vsync") and options["vsync"] is bool:
		vsync = bool(options["vsync"])
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if vsync else DisplayServer.VSYNC_DISABLED)
	if options.has("fullscreen") and options["fullscreen"] is bool:
		fullscreen = bool(options["fullscreen"])
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if fullscreen else DisplayServer.WINDOW_MODE_WINDOWED)
	if options.has("fps_cap") and _is_number(options["fps_cap"]):
		fps_cap = maxi(0, int(options["fps_cap"]))
		Engine.max_fps = fps_cap

func _apply_shadows(level: String) -> void:
	var s: Dictionary = SHADOW_LEVELS[level]
	var atlas: int = int(s["atlas"])
	if atlas < 0:
		atlas = _orig_atlas
	shadow_atlas_size = atlas
	RenderingServer.directional_shadow_atlas_set_size(atlas, true)
	var scale: float = float(s["dist_scale"])
	var mode: int = int(s["mode"])
	if _sun != null:
		_sun.directional_shadow_max_distance = _orig_sun_dist * scale
		_sun.directional_shadow_mode = mode if mode >= 0 else _orig_sun_mode
	if _moon != null:
		_moon.directional_shadow_max_distance = _orig_moon_dist * scale
		_moon.directional_shadow_mode = mode if mode >= 0 else _orig_moon_mode

func _apply_sky(level: String) -> void:
	if _env == null or _env.sky == null:
		return
	var s: Dictionary = SKY_LEVELS[level]
	var radiance: int = int(s["radiance"])
	var process: int = int(s["process"])
	_env.sky.radiance_size = radiance if radiance >= 0 else _orig_radiance
	_env.sky.process_mode = process if process >= 0 else _orig_process

func _apply_scenery(range_factor: float, density: float, peak_dist: float) -> void:
	var rng := range_factor * view_distance
	for e in _multimeshes:
		var node: MultiMeshInstance3D = e[0]
		if not is_instance_valid(node):
			continue
		node.visibility_range_end = maxf(MIN_VISIBILITY, float(e[1]) * rng)
		var mm: MultiMesh = node.multimesh
		if mm != null:
			if density >= 0.999:
				mm.visible_instance_count = -1
			else:
				mm.visible_instance_count = maxi(1, int(ceil(float(mm.instance_count) * density)))
	var dist := peak_dist * view_distance
	for e in _peaks:
		var node: MeshInstance3D = e[0]
		if not is_instance_valid(node):
			continue
		node.visible = bool(e[1]) and float(e[2]) <= dist

func _apply_particles(scale: float) -> void:
	for e in _particles:
		var node: GPUParticles3D = e[0]
		if not is_instance_valid(node):
			continue
		var amount: int = int(e[1])
		node.amount = amount if scale >= 0.999 else maxi(1, int(round(float(amount) * scale)))

func _stick_environment() -> void:
	if _env != null:
		if _env.ssao_enabled != _want_ssao:
			_env.ssao_enabled = _want_ssao
		if _env.ssil_enabled != _want_ssil:
			_env.ssil_enabled = _want_ssil
		if _env.sdfgi_enabled != _want_sdfgi:
			_env.sdfgi_enabled = _want_sdfgi
		if _env.volumetric_fog_enabled != _want_volumetric:
			_env.volumetric_fog_enabled = _want_volumetric
	if _viewport != null and _viewport.use_taa != _want_taa:
		_viewport.use_taa = _want_taa

static func _is_number(v: Variant) -> bool:
	return typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT

static func _str_opt(options: Dictionary, key: String, fallback: String, allowed: Array) -> String:
	if options.has(key) and options[key] is String and allowed.has(String(options[key])):
		return String(options[key])
	return fallback

static func _bool_opt(options: Dictionary, key: String, fallback: bool) -> bool:
	if options.has(key) and options[key] is bool:
		return bool(options[key])
	return fallback

static func _num_opt(options: Dictionary, key: String, fallback: float, lo: float, hi: float) -> float:
	if options.has(key) and _is_number(options[key]):
		return clampf(float(options[key]), lo, hi)
	return fallback
