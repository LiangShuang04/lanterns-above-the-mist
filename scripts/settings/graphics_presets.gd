class_name GraphicsPresets
## Graphics quality presets and the one place that turns options into engine calls
## (viewport scaling/FSR/TAA, window mode/vsync, fps cap, shadows, WorldEnvironment
## SSAO/SSIL/SDFGI/volumetric fog, sky detail, view distance).
## Options keys (agreed with the graphics team):
##   preset low|medium|high|ultra|auto, render_scale 0.5-1.0, fsr off|fsr1|fsr2,
##   vsync bool, fullscreen bool, fps_cap 0 or 30-240, shadows low|medium|high|ultra,
##   ssao bool, ssil bool, sdfgi bool, volumetric_fog bool, taa bool,
##   sky_detail low|medium|high|ultra, view_distance 0.5-1.5.
## After applying, every node in group "graphics_options" gets
## apply_preset(preset: String, options: Dictionary). Any preset other than "auto" sets
## `done` on scripts/quality.gd nodes (duck typing) so the automatic step-down stops.

const PRESET_NAMES := ["low", "medium", "high", "ultra", "auto"]
const KEYS := ["preset", "render_scale", "fsr", "vsync", "fullscreen", "fps_cap", "shadows", "ssao", "ssil", "sdfgi", "volumetric_fog", "taa", "sky_detail", "view_distance"]
const GRAPHICS_KEYS := ["render_scale", "fsr", "vsync", "fullscreen", "fps_cap", "shadows", "ssao", "ssil", "sdfgi", "volumetric_fog", "taa", "sky_detail", "view_distance"]
const FSR_MODES := ["off", "fsr1", "fsr2"]
const SHADOW_LEVELS := ["low", "medium", "high", "ultra"]
const SKY_LEVELS := ["low", "medium", "high", "ultra"]

const PRESETS := {
	"low": {"render_scale": 0.67, "fsr": "fsr2", "vsync": true, "fullscreen": false, "fps_cap": 60, "shadows": "low", "ssao": false, "ssil": false, "sdfgi": false, "volumetric_fog": false, "taa": false, "sky_detail": "low", "view_distance": 0.7},
	"medium": {"render_scale": 0.85, "fsr": "fsr2", "vsync": true, "fullscreen": false, "fps_cap": 60, "shadows": "medium", "ssao": true, "ssil": false, "sdfgi": false, "volumetric_fog": true, "taa": false, "sky_detail": "medium", "view_distance": 1.0},
	"high": {"render_scale": 1.0, "fsr": "off", "vsync": true, "fullscreen": false, "fps_cap": 0, "shadows": "high", "ssao": true, "ssil": true, "sdfgi": false, "volumetric_fog": true, "taa": false, "sky_detail": "high", "view_distance": 1.0},
	"ultra": {"render_scale": 1.0, "fsr": "off", "vsync": true, "fullscreen": false, "fps_cap": 0, "shadows": "ultra", "ssao": true, "ssil": true, "sdfgi": true, "volumetric_fog": true, "taa": true, "sky_detail": "ultra", "view_distance": 1.3},
}
const VOLUMETRIC_FOG_PROPS := [
	"volumetric_fog_enabled", "volumetric_fog_albedo", "volumetric_fog_anisotropy",
	"volumetric_fog_ambient_inject", "volumetric_fog_density", "volumetric_fog_detail_spread",
	"volumetric_fog_emission", "volumetric_fog_emission_energy", "volumetric_fog_gi_inject",
	"volumetric_fog_length", "volumetric_fog_sky_affect",
	"volumetric_fog_temporal_reprojection_amount", "volumetric_fog_temporal_reprojection_enabled",
]
const SHADOW_ATLAS := {"low": 1024, "medium": 2048, "high": 4096, "ultra": 8192}
const SKY_RADIANCE := {"low": Sky.RADIANCE_SIZE_64, "medium": Sky.RADIANCE_SIZE_128, "high": Sky.RADIANCE_SIZE_256, "ultra": Sky.RADIANCE_SIZE_512}

## Auto picks a preset from the video adapter name: software -> low, Intel -> medium,
## everything else -> high.
static func resolve_preset(preset: String) -> String:
	var p := preset.to_lower()
	if p == "auto":
		var name := ""
		if RenderingServer.has_method("get_video_adapter_name"):
			name = str(RenderingServer.get_video_adapter_name()).to_lower()
		if name.contains("llvmpipe") or name.contains("swiftshader") or name.contains("software"):
			return "low"
		if name.contains("intel"):
			return "medium"
		return "high"
	return p if PRESETS.has(p) else "high"

## Coerces one graphics option to its documented type and range.
static func coerce_value(key: String, value: Variant, fallback: Variant) -> Variant:
	match key:
		"preset":
			var p := str(value).to_lower()
			return p if PRESET_NAMES.has(p) else "auto"
		"render_scale":
			return clampf(_num(value, float(fallback)), 0.5, 1.0)
		"fsr":
			var f := str(value).to_lower()
			return f if FSR_MODES.has(f) else str(fallback)
		"vsync", "fullscreen", "ssao", "ssil", "sdfgi", "volumetric_fog", "taa":
			return bool(value) if value is bool else fallback
		"fps_cap":
			var n := int(value) if (value is int or value is float) else int(fallback)
			return 0 if n <= 0 else clampi(n, 30, 240)
		"shadows":
			var s := str(value).to_lower()
			return s if SHADOW_LEVELS.has(s) else str(fallback)
		"sky_detail":
			var d := str(value).to_lower()
			return d if SKY_LEVELS.has(d) else str(fallback)
		"view_distance":
			return clampf(_num(value, float(fallback)), 0.5, 1.5)
	return value

static func _num(v: Variant, fallback: float) -> float:
	return float(v) if (v is float or v is int) else fallback

## The full option dictionary for a preset, with optional overrides applied and clamped.
## `preset` stays the requested name (so "auto" is preserved); the other keys are the
## resolved values of the effective preset (auto resolves first).
static func preset_options(preset: String, overrides: Dictionary = {}) -> Dictionary:
	var p := preset.to_lower()
	if not PRESET_NAMES.has(p):
		p = "auto"
	var base: Dictionary = PRESETS[resolve_preset(p)].duplicate()
	var out := {"preset": p}
	for k in GRAPHICS_KEYS:
		out[k] = base[k]
	for k in GRAPHICS_KEYS:
		if overrides.has(k):
			out[k] = coerce_value(k, overrides[k], out[k])
	return out

## Applies a preset (plus overrides) to the current tree: viewport, window, RenderingServer,
## every WorldEnvironment, cameras/lights (view distance), the "graphics_options" group and
## the automatic quality step-down. Returns the full resolved option dictionary.
static func apply_preset(preset: String = "auto", options: Dictionary = {}, tree: SceneTree = null) -> Dictionary:
	var t: SceneTree = tree if tree != null else Engine.get_main_loop() as SceneTree
	var opts := preset_options(preset, options)
	if t == null:
		return opts
	var vp := t.root.get_viewport()
	if vp != null:
		_apply_viewport(vp, opts)
	_apply_window(opts)
	var envs := _world_environments(t)
	for we in envs:
		_apply_environment(we.environment, opts)
	_apply_view_distance(t, opts)
	RenderingServer.directional_shadow_atlas_set_size(int(SHADOW_ATLAS[opts.shadows]), true)
	for n in t.get_nodes_in_group("graphics_options"):
		if n.has_method("apply_preset"):
			n.call("apply_preset", str(opts.preset), opts.duplicate(true))
	if str(opts.preset) != "auto":
		for n in _quality_nodes(t):
			if "done" in n:
				n.set("done", true)
	return opts

static func _apply_viewport(vp: Viewport, opts: Dictionary) -> void:
	vp.scaling_3d_scale = float(opts.render_scale)
	match str(opts.fsr):
		"fsr1":
			vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR
		"fsr2":
			vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
		_:
			vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	if "use_taa" in vp:
		vp.set("use_taa", bool(opts.taa))

static func _apply_window(opts: Dictionary) -> void:
	Engine.max_fps = int(opts.fps_cap)
	if DisplayServer.get_name() == "headless":
		return
	# Tool and test scripts (custom main loop scripts) manage their own window/vsync.
	var ml := Engine.get_main_loop()
	if ml != null and ml.get_script() != null:
		return
	var mode := DisplayServer.window_get_mode()
	var is_full := mode == DisplayServer.WINDOW_MODE_FULLSCREEN or mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN
	if bool(opts.fullscreen) != is_full:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if bool(opts.fullscreen) else DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if bool(opts.vsync) else DisplayServer.VSYNC_DISABLED)

static func _apply_environment(env: Environment, opts: Dictionary) -> void:
	if env == null:
		return
	env.ssao_enabled = bool(opts.ssao)
	env.ssil_enabled = bool(opts.ssil)
	env.sdfgi_enabled = bool(opts.sdfgi)
	_apply_volumetric_fog(env, bool(opts.volumetric_fog))
	if env.sky != null:
		env.sky.radiance_size = int(SKY_RADIANCE[str(opts.sky_detail)])

## Presets never invent fog: true means "keep what the world environment authored" (its
## original enabled flag, density and the rest), false forces it off. The authored values
## are remembered the first time an environment is touched, so turning the option back on
## restores them.
static func _apply_volumetric_fog(env: Environment, enabled: bool) -> void:
	if not env.has_meta("graphics_presets_fog_original"):
		var stored := {}
		for p in VOLUMETRIC_FOG_PROPS:
			if p in env:
				stored[p] = env.get(p)
		env.set_meta("graphics_presets_fog_original", stored)
	var orig: Dictionary = env.get_meta("graphics_presets_fog_original")
	if enabled:
		for p in orig:
			env.set(p, orig[p])
	elif "volumetric_fog_enabled" in env:
		env.set("volumetric_fog_enabled", false)

static func _apply_view_distance(t: SceneTree, opts: Dictionary) -> void:
	var mult := float(opts.view_distance)
	var roots := _scene_roots(t)
	for r in roots:
		var cams: Array = []
		if r is Camera3D:
			cams.append(r)
		cams.append_array(r.find_children("*", "Camera3D", true, false))
		for cam in cams:
			if not cam.has_meta("options_base_far"):
				cam.set_meta("options_base_far", cam.far)
			cam.far = float(cam.get_meta("options_base_far")) * mult
		var lights: Array = []
		if r is DirectionalLight3D:
			lights.append(r)
		lights.append_array(r.find_children("*", "DirectionalLight3D", true, false))
		for sun in lights:
			if not sun.has_meta("options_base_shadow_distance"):
				sun.set_meta("options_base_shadow_distance", sun.directional_shadow_max_distance)
			sun.directional_shadow_max_distance = float(sun.get_meta("options_base_shadow_distance")) * mult

static func _scene_roots(t: SceneTree) -> Array:
	if t.current_scene != null:
		return [t.current_scene]
	var out := []
	for c in t.root.get_children():
		if c is Window:
			continue
		out.append(c)
	return out

static func _world_environments(t: SceneTree) -> Array:
	var out := []
	for r in _scene_roots(t):
		if r is WorldEnvironment:
			out.append(r)
		out.append_array(r.find_children("*", "WorldEnvironment", true, false))
	return out

static func _quality_nodes(t: SceneTree) -> Array:
	var out := []
	var seen := {}
	for n in t.get_nodes_in_group("quality"):
		out.append(n)
		seen[n.get_instance_id()] = true
	for r in _scene_roots(t):
		var all: Array = [r]
		all.append_array(r.find_children("*", "", true, false))
		for n in all:
			if seen.has(n.get_instance_id()):
				continue
			var sc = n.get_script()
			if sc != null and str(sc.resource_path).ends_with("quality.gd") and "done" in n:
				out.append(n)
				seen[n.get_instance_id()] = true
	return out
