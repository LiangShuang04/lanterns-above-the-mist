extends SceneTree
## Close-up scan-art captures for judging materials, vegetation and stonework.
##   godot --path . --script res://tools/scan_shots.gd -- <out_dir> [label]
## Loads main.tscn, waits for the world, hides the HUD and saves
## <out_dir>/<label>_<view>.png from a free camera for: far_peaks, pines, dais,
## pillars, ruin_wall, mud, high_ground, start_ground.
## Every eye/target is derived from the built world (Scenery, SectTemple, Ruins,
## terrain paint) so the views follow the seeded layout. Headless runs print the
## same plan and skip the PNGs (no renderer); the pines view needs the windowed
## MultiMesh transforms, so headless reports it skipped.

const MAIN_SCENE := "res://scenes/main.tscn"
const SETTLE_FRAMES := 120
const SHOT_FRAMES := 6
const CAM_NEAR := 0.05
const CAM_FAR := 4000.0
const CAM_FOV := 55.0
const PINE_FOV := 50.0
const OPENING_HOUR := 16.5
const VIEWS := ["far_peaks", "pines", "dais", "pillars", "ruin_wall", "mud", "high_ground", "start_ground"]
const MAP_EDGE := 63.0
const MAP_LIMIT := 62.0
const BLOCKER_MARGIN := 0.25
const MIN_EYE_CLEARANCE := 0.35
const CAM_READBACK_EPS := 0.01
const CAM_DIR_DOT_MIN := 0.999

## Scenery meshes (karst peaks, cliff scans, floating peaks) have no collision, so the
## physics raycasts cannot see them; their vertices are sampled into a coarse height grid
## and the eye/look lines are checked against it.
const SCENERY_HEIGHT_CELL := 2.0
const SCENERY_CLEAR_EYE := 0.8
const SCENERY_CLEAR_SIGHT := 0.4
const SCENERY_SAMPLE_STEP := 0.5
const SCENERY_SIGHT_END := 0.85
const SCENERY_SUBJECT_SKIP_RADIUS := 26.0

## far_peaks: from the start area (right of the player so the hero never blocks the view)
## toward the floating mountains over the far ridges.
const FAR_PEAK_FALLBACK := Vector3(-10.0, 15.0, -185.0)
const FAR_PEAK_LOOK_UP := 4.0
const FAR_PEAK_EYE_XZ := Vector2(6.0, 4.0)
const FAR_PEAK_EYE_HEIGHT := 2.6

## pines: the pine clump closest to the play area, seen from just outside the peak's rim
## (outward of the crown, so the eye is in open air above the cliff, never in the rock).
const PINE_LOCAL_HEIGHT := 3.2
const PINE_CANOPY_FACTOR := 0.32
const PINE_CLUMP_RADIUS := 8.0
const PINE_CLUMP_RISE := 5.0
const PINE_CLUMP_MIN_COUNT := 2
const PINE_CAMERA_MARGIN := 4.0
const PINE_EYE_HEIGHTS := [0.55, 0.95, 1.35]
const PINE_DIST_MULTS := [1.0, 1.5, 2.2]
const PINE_TOP_TILTS := [0.5, 2.0]
const PINE_TOP_HEIGHT_FACTOR := 2.6
const PINE_TOP_TARGET_FACTOR := 0.95

## dais: the temple's round meditation dais, 7 m out and 2.6 m up.
const DAIS_FALLBACK_XZ := Vector2(16.0, 12.0)
const DAIS_CAMERA_DIST := 7.0
const DAIS_CAMERA_HEIGHT := 2.6
const DAIS_LOOK_UP := 0.45
const DAIS_LOOK_HEIGHT := 1.2
const DAIS_CAMERA_TRIES := 16
const DAIS_COLUMN_CLEAR := 1.1

## pillars: the paifang gate's stone pillars, framed from the old path.
const PILLAR_CAMERA_DISTS := [4.2, 5.2, 6.2]
const PILLAR_CAMERA_HEIGHT := 2.0
const PILLAR_LOOK_HEIGHT := 2.2

## ruin_wall: 2.5 m out from a ruin's wall, facing it from the start side.
const RUIN_WALL_MIN_LENGTH := 2.0
const RUIN_WALL_MAX_THICKNESS := 2.6
const RUIN_CAMERA_DIST := 2.5
const RUIN_CAMERA_HEIGHT := 1.6
const RUIN_LOOK_MAX_HEIGHT := 1.4

## ground close-ups.
const BASE_CAMERA_HEIGHT := 1.7
const GROUND_SCAN_HALF := 54
const MUD_SCAN_STEP := 2
const MUD_MIN_WEIGHT := 0.5
const MUD_MAX_DIST := 46.0
const MUD_CAMERA_DIST := 3.0
const MUD_SHADOW_RAY := 120.0
const MUD_SHADOW_LIFT := 0.35
const HIGH_CAMERA_DIST := 3.2
const HIGH_CAMERA_HEIGHT := 1.8
const START_GROUND_TARGET := Vector2(0.0, -3.0)
const START_CAMERA_DIST := 3.4
const START_CAMERA_PREFER := Vector2(0.55, 0.84)
const GROUND_CAMERA_ANGLES := [0.0, 0.52, -0.52, 1.05, -1.05, 1.57, -1.57, 2.1, -2.1, 2.62, -2.62, PI]

var _main: Node3D
var _terrain: Terrain3D
var _blockers: Array[AABB] = []
var _exclude: Array[RID] = []
var _scenery_cells: Dictionary = {}
var _fail := false

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var out_dir: String = args[0] if args.size() > 0 else "user://scan_shots"
	var label: String = args[1] if args.size() > 1 else "scan"
	call_deferred("_run", out_dir, label)

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _run(out_dir: String, label: String) -> void:
	DirAccess.make_dir_recursive_absolute(out_dir)
	var main := load(MAIN_SCENE).instantiate() as Node3D
	if main == null:
		push_error("scan_shots: cannot load %s" % MAIN_SCENE)
		quit(1)
		return
	_main = main
	root.add_child(main)
	current_scene = main
	await _frames(SETTLE_FRAMES)
	_terrain = main.get_node_or_null("Terrain") as Terrain3D
	var player := main.get_node_or_null("Player") as Node3D
	if player != null and player is CollisionObject3D:
		_exclude.append((player as CollisionObject3D).get_rid())
	var dn := main.get_node_or_null("DayNight") as DayNight
	if dn != null:
		dn.paused = true
		dn.set_hour(OPENING_HOUR)
	var weather := main.get_node_or_null("Weather") as Weather
	if weather != null:
		weather.force_state("clear")
	_hide_hud(main)
	_collect_blockers(main)
	_collect_scenery(main)
	await physics_frame
	var sun_dir := _sun_direction(main, dn)
	var cam := Camera3D.new()
	cam.name = "ScanShotCam"
	cam.near = CAM_NEAR
	cam.far = CAM_FAR
	main.add_child(cam)
	cam.make_current()
	var shots := {
		"far_peaks": _view_far_peaks(main),
		"pines": _view_pines(main),
		"dais": _view_dais(main),
		"pillars": _view_pillars(main),
		"ruin_wall": _view_ruin_wall(main),
		"mud": _view_mud(main, sun_dir),
		"high_ground": _view_high_ground(),
		"start_ground": _view_start_ground(),
	}
	var seen: Dictionary = {}
	for view in VIEWS:
		var spec: Dictionary = shots.get(view, {})
		if spec.is_empty() or spec.has("skip"):
			continue
		var e: Vector3 = spec["eye"]
		var t: Vector3 = spec["target"]
		var key := "%f|%f|%f|%f|%f|%f" % [e.x, e.y, e.z, t.x, t.y, t.z]
		var prev: Variant = seen.get(key, null)
		if prev != null:
			_fail = true
			print("ERROR: %s and %s share the same eye/target (%s)" % [str(prev), view, key])
		else:
			seen[key] = view
	for view in VIEWS:
		var spec: Dictionary = shots.get(view, {})
		if spec.is_empty():
			print("%-12s skipped: no placement found" % view)
			continue
		if spec.has("skip"):
			print("%-12s skipped: %s" % [view, str(spec["skip"])])
			continue
		var eye: Vector3 = spec.get("eye", Vector3.ZERO)
		var target: Vector3 = spec.get("target", Vector3.ZERO)
		var fov: float = float(spec.get("fov", CAM_FOV))
		var note: String = str(spec.get("note", ""))
		var blocked: bool = bool(spec.get("blocked", false))
		await _shoot(cam, out_dir, label, view, eye, target, fov, blocked, note)
	quit(1 if _fail else 0)

func _hide_hud(main: Node3D) -> void:
	for n in main.find_children("*", "CanvasLayer", true, false):
		(n as CanvasLayer).visible = false

func _shoot(cam: Camera3D, out_dir: String, label: String, view: String, eye: Vector3, target: Vector3, fov: float, blocked: bool, note: String) -> void:
	cam.fov = fov
	cam.global_position = eye
	if eye.distance_to(target) > 0.001:
		cam.look_at(target, Vector3.UP)
	else:
		cam.rotation = Vector3.ZERO
	await _frames(SHOT_FRAMES)
	var want_dir := Vector3(0.0, 0.0, -1.0)
	if eye.distance_to(target) > 0.001:
		want_dir = (target - eye).normalized()
	var actual_eye := cam.global_position
	var actual_dir := -cam.global_transform.basis.z
	if actual_eye.distance_to(eye) > CAM_READBACK_EPS or actual_dir.dot(want_dir) < CAM_DIR_DOT_MIN:
		await _frames(SHOT_FRAMES)
		actual_eye = cam.global_position
		actual_dir = -cam.global_transform.basis.z
		if actual_eye.distance_to(eye) > CAM_READBACK_EPS or actual_dir.dot(want_dir) < CAM_DIR_DOT_MIN:
			_fail = true
			print("ERROR: %s camera did not move: eye(%.1f, %.1f, %.1f) looking (%.2f, %.2f, %.2f), wanted eye(%.1f, %.1f, %.1f)" % [view, actual_eye.x, actual_eye.y, actual_eye.z, actual_dir.x, actual_dir.y, actual_dir.z, eye.x, eye.y, eye.z])
	var path := "%s/%s_%s.png" % [out_dir, label, view]
	var img: Image = null
	var vp := root.get_viewport()
	# The headless dummy renderer has no texture to read and errors on get_image().
	if DisplayServer.get_name() != "headless" and vp != null:
		var tex := vp.get_texture()
		if tex != null:
			var got := tex.get_image()
			if got != null and not got.is_empty() and got.get_width() > 0 and got.get_height() > 0:
				img = got
	var info := "%-12s eye(%.1f, %.1f, %.1f) -> target(%.1f, %.1f, %.1f) fov %.0f" % [view, eye.x, eye.y, eye.z, target.x, target.y, target.z, fov]
	if note != "":
		info += "  [%s]" % note
	if blocked:
		info += "  WARN: look not clear of geometry"
	if absf(eye.x) <= MAP_LIMIT and absf(eye.z) <= MAP_LIMIT and eye.y < _terrain_height(eye.x, eye.z) + MIN_EYE_CLEARANCE:
		info += "  WARN: eye close to the ground"
	if img != null:
		var err := img.save_png(path)
		if err == OK:
			info += "  mean %.3f  saved %s" % [_mean_lum(img), path]
		else:
			info += "  save_png error %d" % err
	else:
		info += "  (no image in this renderer; skipped)"
	print(info)

# --- the eight views ------------------------------------------------------------------------

func _view_far_peaks(main: Node3D) -> Dictionary:
	var target := FAR_PEAK_FALLBACK
	var floats := main.get_node_or_null("Scenery/FloatingPeaks")
	if floats != null:
		var best: MeshInstance3D = null
		var best_score := INF
		for c in floats.get_children():
			if not c is MeshInstance3D:
				continue
			var node := c as MeshInstance3D
			var mv: Variant = node.get_meta("base_position", node.position)
			var bp: Vector3 = mv if mv is Vector3 else node.position
			var score := absf(bp.x - FAR_PEAK_FALLBACK.x) + absf(bp.y - FAR_PEAK_FALLBACK.y)
			if score < best_score:
				best_score = score
				best = node
		if best != null:
			target = best.global_position + Vector3.UP * FAR_PEAK_LOOK_UP
	var eye := Vector3(FAR_PEAK_EYE_XZ.x, _terrain_height(FAR_PEAK_EYE_XZ.x, FAR_PEAK_EYE_XZ.y) + FAR_PEAK_EYE_HEIGHT, FAR_PEAK_EYE_XZ.y)
	var blocked := _inside_scenery(eye, SCENERY_CLEAR_EYE) or not _sight_clear(eye, target, Vector2(target.x, target.z))
	return {"eye": eye, "target": target, "fov": CAM_FOV, "note": "floating mountains and far ridges", "blocked": blocked}

func _view_pines(main: Node3D) -> Dictionary:
	var pines: MultiMeshInstance3D = null
	var scenery := main.get_node_or_null("Scenery")
	if scenery != null:
		pines = scenery.find_child("Pines", true, false) as MultiMeshInstance3D
	if pines == null:
		pines = main.find_child("Pines", true, false) as MultiMeshInstance3D
	if pines == null or pines.multimesh == null:
		return {}
	var mm := pines.multimesh
	var count := mm.instance_count
	if count <= 0:
		return {}
	var xfs: Array[Transform3D] = []
	xfs.resize(count)
	for i in count:
		xfs[i] = mm.get_instance_transform(i)
	# Headless runs use the dummy renderer, which keeps no MultiMesh transforms (all identity).
	if xfs[0].origin.length() < 0.01 and xfs[0].basis.is_equal_approx(Basis.IDENTITY) and xfs[count - 1].origin.length() < 0.01:
		return {"skip": "headless dummy renderer hides MultiMesh transforms (run windowed)"}
	# Seed: the tree closest to the play area that belongs to a clump.
	var seed_i := -1
	var seed_rad := INF
	for i in count:
		var o := xfs[i].origin
		var r := Vector2(o.x, o.z).length()
		if r >= seed_rad:
			continue
		var near := 0
		for j in count:
			var oj := xfs[j].origin
			if Vector2(oj.x - o.x, oj.z - o.z).length() <= PINE_CLUMP_RADIUS and absf(oj.y - o.y) <= PINE_CLUMP_RISE:
				near += 1
				if near >= PINE_CLUMP_MIN_COUNT:
					break
		if near >= PINE_CLUMP_MIN_COUNT:
			seed_rad = r
			seed_i = i
	if seed_i < 0:
		seed_i = 0
	var seed_o := xfs[seed_i].origin
	var members: Array[Transform3D] = []
	var sum := Vector3.ZERO
	var height_sum := 0.0
	for xf in xfs:
		var o := xf.origin
		if Vector2(o.x - seed_o.x, o.z - seed_o.z).length() <= PINE_CLUMP_RADIUS and absf(o.y - seed_o.y) <= PINE_CLUMP_RISE:
			members.append(xf)
			sum += o
			height_sum += PINE_LOCAL_HEIGHT * xf.basis.get_scale().y
	var n := members.size()
	if n == 0:
		return {}
	var centroid := sum / float(n)
	var avg_h := height_sum / float(n)
	var reach := 0.0
	for xf in members:
		var o := xf.origin
		var sy := xf.basis.get_scale().y
		var r := Vector2(o.x - centroid.x, o.z - centroid.z).length() + PINE_CANOPY_FACTOR * PINE_LOCAL_HEIGHT * sy
		reach = maxf(reach, r)
	var out := Vector2(centroid.x, centroid.z)
	if out.length() < 0.01:
		out = Vector2(0.0, -1.0)
	var dir := out.normalized()
	var base_dist := reach + PINE_CAMERA_MARGIN
	var target := centroid + Vector3.UP * (avg_h * 0.45)
	var note := "%d pines, %.1f m tall, reach %.1f m" % [n, avg_h, reach]
	for hf in PINE_EYE_HEIGHTS:
		for dm in PINE_DIST_MULTS:
			for off in GROUND_CAMERA_ANGLES:
				var d := dir.rotated(float(off))
				var eye := centroid + Vector3(d.x, 0.0, d.y) * (base_dist * float(dm)) + Vector3.UP * (avg_h * float(hf))
				if _inside_blocker(eye) or _inside_scenery(eye, SCENERY_CLEAR_EYE):
					continue
				if absf(eye.x) <= MAP_LIMIT and absf(eye.z) <= MAP_LIMIT and eye.y < _terrain_height(eye.x, eye.z) + MIN_EYE_CLEARANCE:
					continue
				if not _line_clear(eye, target):
					continue
				return {"eye": eye, "target": target, "fov": PINE_FOV, "note": note}
	var top_target := centroid + Vector3.UP * (avg_h * PINE_TOP_TARGET_FACTOR)
	for tilt in PINE_TOP_TILTS:
		var top_eye := centroid + Vector3(dir.x, 0.0, dir.y) * float(tilt) + Vector3.UP * (avg_h * PINE_TOP_HEIGHT_FACTOR)
		if _inside_blocker(top_eye) or _inside_scenery(top_eye, SCENERY_CLEAR_EYE):
			continue
		if not _line_clear(top_eye, top_target):
			continue
		return {"eye": top_eye, "target": top_target, "fov": PINE_FOV, "note": note + ", seen from above"}
	var eye := centroid + Vector3(dir.x, 0.0, dir.y) * base_dist + Vector3.UP * (avg_h * float(PINE_EYE_HEIGHTS[0]))
	return {"eye": eye, "target": target, "fov": PINE_FOV, "note": note + ", no clear angle found", "blocked": true}

func _view_dais(main: Node3D) -> Dictionary:
	var sect := main.get_node_or_null("SectTemple")
	var dais := Vector3(DAIS_FALLBACK_XZ.x, 0.0, DAIS_FALLBACK_XZ.y)
	if sect != null:
		var dv: Variant = sect.get("dais_position")
		if dv is Vector3 and (dv as Vector3) != Vector3.ZERO:
			dais = dv
		else:
			var dnode := sect.get_node_or_null("Dais") as Node3D
			if dnode != null:
				dais = dnode.global_position
	dais.y = _terrain_height(dais.x, dais.z)
	var target := dais + Vector3.UP * DAIS_LOOK_UP
	var cols := _temple_columns(sect)
	var base := Vector2(-dais.x, -dais.z)
	if base.length() < 0.01:
		base = Vector2(0.0, 1.0)
	base = base.normalized()
	var fallback_eye := Vector3.ZERO
	for i in DAIS_CAMERA_TRIES:
		var a := TAU * float(i) / float(DAIS_CAMERA_TRIES)
		var dir := base.rotated(a)
		var eye := Vector3(dais.x + dir.x * DAIS_CAMERA_DIST, 0.0, dais.z + dir.y * DAIS_CAMERA_DIST)
		eye.y = _terrain_height(eye.x, eye.z) + DAIS_CAMERA_HEIGHT
		if fallback_eye == Vector3.ZERO:
			fallback_eye = eye
		if _inside_blocker(eye) or _inside_scenery(eye, SCENERY_CLEAR_EYE) or _near_point(eye, cols, DAIS_COLUMN_CLEAR):
			continue
		if _line_clear(eye, dais + Vector3.UP * DAIS_LOOK_HEIGHT):
			return {"eye": eye, "target": target, "fov": CAM_FOV, "note": "%d columns nearby" % cols.size()}
	return {"eye": fallback_eye, "target": target, "fov": CAM_FOV, "blocked": true}

func _view_pillars(main: Node3D) -> Dictionary:
	var sect := main.get_node_or_null("SectTemple")
	if sect == null:
		return {}
	var mid := Vector3.ZERO
	var tangent := Vector3(0.0, 0.0, -1.0)
	var gp: Variant = sect.get("_gate_pillars")
	if gp is Array and (gp as Array).size() >= 2:
		var pa: Vector2 = (gp as Array)[0]
		var pb: Vector2 = (gp as Array)[1]
		mid = Vector3((pa.x + pb.x) * 0.5, 0.0, (pa.y + pb.y) * 0.5)
		var across := Vector3(pb.x - pa.x, 0.0, pb.y - pa.y)
		if across.length() > 0.01:
			across = across.normalized()
			tangent = Vector3(-across.z, 0.0, across.x)
	else:
		var gv: Variant = sect.get("gate_position")
		if gv is Vector3:
			mid = gv
	if mid == Vector3.ZERO and mid.x == 0.0 and mid.z == 0.0:
		var gate := sect.get_node_or_null("Gate") as Node3D
		if gate != null:
			mid = gate.global_position
	mid.y = _terrain_height(mid.x, mid.z)
	if tangent.dot(Vector3(-mid.x, 0.0, -mid.z)) < 0.0:
		tangent = -tangent
	var target := mid + Vector3.UP * PILLAR_LOOK_HEIGHT
	var eye := Vector3.ZERO
	for d in PILLAR_CAMERA_DISTS:
		var c := mid + tangent * float(d)
		c.y = _terrain_height(c.x, c.z) + PILLAR_CAMERA_HEIGHT
		eye = c
		if _inside_blocker(eye) or _inside_scenery(eye, SCENERY_CLEAR_EYE):
			continue
		if _line_clear(eye, target):
			return {"eye": eye, "target": target, "fov": CAM_FOV, "note": "gate pillars at (%0.1f, %0.1f)" % [mid.x, mid.z]}
	if eye == Vector3.ZERO:
		return {}
	return {"eye": eye, "target": target, "fov": CAM_FOV, "blocked": true}

func _view_ruin_wall(main: Node3D) -> Dictionary:
	var ruins := main.get_node_or_null("Ruins")
	if ruins == null:
		return {}
	var best: Dictionary = {}
	var best_score := INF
	for body in ruins.get_children():
		if not body is StaticBody3D:
			continue
		var cs := (body as Node).get_node_or_null("CollisionShape3D") as CollisionShape3D
		if cs == null or not cs.shape is BoxShape3D:
			continue
		var size: Vector3 = (cs.shape as BoxShape3D).size
		if maxf(size.x, size.z) < RUIN_WALL_MIN_LENGTH or minf(size.x, size.z) > RUIN_WALL_MAX_THICKNESS:
			continue
		var aabb := _shape_aabb(cs)
		var center := aabb.get_center()
		var to_start := Vector3(-center.x, 0.0, -center.z)
		if to_start.length() < 0.01:
			continue
		var dir := to_start.normalized()
		var face := _aabb_support(aabb, dir)
		var eye := Vector3(center.x + dir.x * (face + RUIN_CAMERA_DIST), 0.0, center.z + dir.z * (face + RUIN_CAMERA_DIST))
		eye.y = _terrain_height(eye.x, eye.z) + RUIN_CAMERA_HEIGHT
		if _inside_blocker(eye) or _inside_scenery(eye, SCENERY_CLEAR_EYE):
			continue
		var wall_pt := Vector3(center.x + dir.x * face, 0.0, center.z + dir.z * face)
		var look_h := minf(RUIN_LOOK_MAX_HEIGHT, aabb.size.y * 0.6)
		var target := Vector3(wall_pt.x, _terrain_height(wall_pt.x, wall_pt.z) + look_h, wall_pt.z)
		var score := Vector2(center.x, center.z).length()
		if score < best_score:
			best_score = score
			best = {"eye": eye, "target": target, "fov": CAM_FOV, "note": "%s size (%.1f, %.1f, %.1f)" % [str((body as Node).name), size.x, size.y, size.z]}
	if best.is_empty():
		return {}
	var be: Vector3 = best["eye"]
	var bt: Vector3 = best["target"]
	var from := bt.lerp(be, 0.25)
	if not _line_clear(from, be):
		best["blocked"] = true
	return best

func _view_mud(main: Node3D, sun_dir: Vector3) -> Dictionary:
	var best: Dictionary = {}
	var fallback: Dictionary = {}
	var mud_slot := -1
	if _terrain != null and _terrain.data != null:
		var slots := GroundPaint.layer_slots(_terrain)
		mud_slot = slots[GroundPaint.LAYER_MUD]
	if mud_slot >= 0 and _terrain != null and _terrain.data != null:
		var data: Terrain3DData = _terrain.data
		var half := GROUND_SCAN_HALF
		var step := MUD_SCAN_STEP
		for ix in range(-half, half + 1, step):
			for iz in range(-half, half + 1, step):
				var x := float(ix)
				var z := float(iz)
				var p := Vector3(x, 0.0, z)
				var w := _layer_weight(data, p, mud_slot)
				if w < MUD_MIN_WEIGHT:
					continue
				var pt := Vector3(x, data.get_height(p), z)
				var d := Vector2(x, z).length()
				var score := w - d * 0.001
				if fallback.is_empty() or score > float(fallback["score"]):
					fallback = {"point": pt, "score": score, "shadow": false}
				if d <= MUD_MAX_DIST and _in_shadow(main, pt, sun_dir):
					if best.is_empty() or score > float(best["score"]):
						best = {"point": pt, "score": score, "shadow": true}
	var chosen: Dictionary = best if not best.is_empty() else fallback
	var target: Vector3
	var shadowed := false
	if chosen.is_empty():
		target = _ground_point(START_GROUND_TARGET.x, START_GROUND_TARGET.y)
	else:
		target = chosen["point"]
		shadowed = bool(chosen["shadow"])
	var prefer := Vector3(-target.x, 0.0, -target.z)
	if prefer.length() < 0.01:
		prefer = Vector3(0.0, 0.0, 1.0)
	var spec := _ground_camera(target, prefer, MUD_CAMERA_DIST, BASE_CAMERA_HEIGHT, CAM_FOV)
	spec["note"] = "shadowed mud" if shadowed else "no shadowed mud found; lit/low mud"
	return spec

func _view_high_ground() -> Dictionary:
	if _terrain == null or _terrain.data == null:
		return {}
	var data: Terrain3DData = _terrain.data
	var best := Vector3.ZERO
	var best_h := -INF
	var half := GROUND_SCAN_HALF
	for ix in range(-half, half + 1):
		for iz in range(-half, half + 1):
			var p := Vector3(float(ix), 0.0, float(iz))
			var h := data.get_height(p)
			if h <= best_h:
				continue
			if _inside_blocker(Vector3(float(ix), h + 0.2, float(iz))):
				continue
			best_h = h
			best = Vector3(float(ix), h, float(iz))
	if best_h == -INF:
		return {}
	var prefer := Vector3(-best.x, 0.0, -best.z)
	if prefer.length() < 0.01:
		prefer = Vector3(0.0, 0.0, 1.0)
	var spec := _ground_camera(best, prefer, HIGH_CAMERA_DIST, HIGH_CAMERA_HEIGHT, CAM_FOV)
	spec["note"] = "highest ground %.2f m at (%0.1f, %0.1f)" % [best.y, best.x, best.z]
	return spec

func _view_start_ground() -> Dictionary:
	var target := _ground_point(START_GROUND_TARGET.x, START_GROUND_TARGET.y)
	var prefer := Vector3(START_CAMERA_PREFER.x, 0.0, START_CAMERA_PREFER.y)
	var spec := _ground_camera(target, prefer, START_CAMERA_DIST, BASE_CAMERA_HEIGHT, CAM_FOV)
	spec["note"] = "ground in front of the start"
	return spec

# --- placement helpers ---------------------------------------------------------------------

func _ground_camera(target: Vector3, prefer: Vector3, dist: float, height: float, fov: float) -> Dictionary:
	var base := Vector2(prefer.x, prefer.z)
	if base.length() < 0.01:
		base = Vector2(0.0, 1.0)
	base = base.normalized()
	var look := target + Vector3.UP * 0.05
	var fallback_eye := Vector3(target.x + base.x * dist, 0.0, target.z + base.y * dist)
	fallback_eye.y = _terrain_height(fallback_eye.x, fallback_eye.z) + height
	for off in GROUND_CAMERA_ANGLES:
		var dir := base.rotated(float(off))
		var eye := Vector3(target.x + dir.x * dist, 0.0, target.z + dir.y * dist)
		eye.y = _terrain_height(eye.x, eye.z) + height
		if _inside_blocker(eye) or _inside_scenery(eye, SCENERY_CLEAR_EYE):
			continue
		if _line_clear(eye, look):
			return {"eye": eye, "target": look, "fov": fov}
	return {"eye": fallback_eye, "target": look, "fov": fov, "blocked": true}

func _terrain_height(x: float, z: float) -> float:
	if _terrain == null or _terrain.data == null:
		return 0.0
	if absf(x) > MAP_EDGE or absf(z) > MAP_EDGE:
		return 0.0
	return _terrain.data.get_height(Vector3(x, 0.0, z))

func _ground_point(x: float, z: float) -> Vector3:
	return Vector3(x, _terrain_height(x, z), z)

func _layer_weight(data: Terrain3DData, p: Vector3, slot: int) -> float:
	var base := data.get_control_base_id(p)
	var over := data.get_control_overlay_id(p)
	var blend := data.get_control_blend(p)
	var w := 0.0
	if base == slot:
		w = maxf(w, 1.0 - blend)
	if over == slot:
		w = maxf(w, blend)
	return w

func _in_shadow(main: Node3D, pt: Vector3, sun_dir: Vector3) -> bool:
	if sun_dir.length() < 0.01:
		return false
	var from := pt + Vector3.UP * MUD_SHADOW_LIFT
	var to := from + sun_dir.normalized() * MUD_SHADOW_RAY
	var space := main.get_world_3d().direct_space_state
	if space == null:
		return false
	var q := PhysicsRayQueryParameters3D.create(from, to, 1, _exclude)
	var hit := space.intersect_ray(q)
	return not hit.is_empty()

func _line_clear(from: Vector3, to: Vector3) -> bool:
	if _main == null:
		return true
	var space := _main.get_world_3d().direct_space_state
	if space == null:
		return true
	var q := PhysicsRayQueryParameters3D.create(from, to, 1, _exclude)
	var hit := space.intersect_ray(q)
	return hit.is_empty() and _sight_clear(from, to)

func _inside_scenery(p: Vector3, margin: float) -> bool:
	return p.y < _scenery_height_at(Vector2(p.x, p.z)) + margin

func _sight_clear(from: Vector3, to: Vector3, skip_around := Vector2.INF) -> bool:
	var steps := maxi(2, int(ceil(from.distance_to(to) / SCENERY_SAMPLE_STEP)))
	var last := maxi(1, int(float(steps) * SCENERY_SIGHT_END))
	for i in last + 1:
		var p := from.lerp(to, float(i) / float(steps))
		if Vector2(p.x - skip_around.x, p.z - skip_around.y).length() <= SCENERY_SUBJECT_SKIP_RADIUS:
			continue
		if p.y < _scenery_height_at(Vector2(p.x, p.z)) + SCENERY_CLEAR_SIGHT:
			return false
	return true

func _scenery_height_at(xz: Vector2) -> float:
	var key := Vector2i(floori(xz.x / SCENERY_HEIGHT_CELL), floori(xz.y / SCENERY_HEIGHT_CELL))
	var v: Variant = _scenery_cells.get(key, null)
	return -INF if v == null else float(v)

func _collect_scenery(main: Node3D) -> void:
	_scenery_cells.clear()
	var scenery := main.get_node_or_null("Scenery")
	if scenery == null:
		return
	for node in scenery.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null:
			continue
		var xf := mi.global_transform
		for si in mi.mesh.get_surface_count():
			var verts: PackedVector3Array = mi.mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX]
			for v in verts:
				var p: Vector3 = xf * v
				var key := Vector2i(floori(p.x / SCENERY_HEIGHT_CELL), floori(p.z / SCENERY_HEIGHT_CELL))
				var cur: float = _scenery_cells.get(key, -INF)
				if p.y > cur:
					_scenery_cells[key] = p.y

func _inside_blocker(p: Vector3) -> bool:
	for a in _blockers:
		if a.grow(BLOCKER_MARGIN).has_point(p):
			return true
	return false

func _near_point(p: Vector3, pts: Array[Vector3], radius: float) -> bool:
	for q in pts:
		if Vector2(q.x - p.x, q.z - p.z).length() < radius:
			return true
	return false

func _temple_columns(sect: Node) -> Array[Vector3]:
	var out: Array[Vector3] = []
	if sect == null:
		return out
	var cols := sect.get_node_or_null("Columns")
	if cols != null:
		for c in cols.get_children():
			if c is Node3D:
				out.append((c as Node3D).global_position)
	return out

func _collect_blockers(main: Node3D) -> void:
	_blockers.clear()
	var ruins := main.get_node_or_null("Ruins")
	if ruins != null:
		for body in ruins.get_children():
			if not body is StaticBody3D:
				continue
			for cs in body.find_children("*", "CollisionShape3D", true, false):
				var a := _collider_aabb(cs as CollisionShape3D)
				if a.size.length() > 0.01:
					_blockers.append(a)
	var sect := main.get_node_or_null("SectTemple")
	if sect != null:
		var col := sect.get_node_or_null("Collision")
		if col != null:
			for cs in col.get_children():
				if cs is CollisionShape3D:
					var a2 := _collider_aabb(cs as CollisionShape3D)
					if a2.size.length() > 0.01:
						_blockers.append(a2)

func _shape_aabb(cs: CollisionShape3D) -> AABB:
	var box := cs.shape as BoxShape3D
	if box == null:
		return AABB()
	var half := box.size * 0.5
	var xf := cs.global_transform
	var aabb := AABB()
	var first := true
	for i in 8:
		var corner := Vector3(
			half.x if (i & 1) != 0 else -half.x,
			half.y if (i & 2) != 0 else -half.y,
			half.z if (i & 4) != 0 else -half.z)
		var p := xf * corner
		if first:
			aabb = AABB(p, Vector3.ZERO)
			first = false
		else:
			aabb = aabb.expand(p)
	return aabb

func _collider_aabb(cs: CollisionShape3D) -> AABB:
	if cs == null or cs.shape == null:
		return AABB()
	if cs.shape is BoxShape3D:
		return _shape_aabb(cs)
	if cs.shape is CylinderShape3D:
		var cyl := cs.shape as CylinderShape3D
		var c := cs.global_position
		var size := Vector3(cyl.radius * 2.0, cyl.height, cyl.radius * 2.0)
		return AABB(c - size * 0.5, size)
	return AABB()

func _aabb_support(aabb: AABB, dir: Vector3) -> float:
	var half := aabb.size * 0.5
	var t := INF
	if absf(dir.x) > 0.0001:
		t = minf(t, half.x / absf(dir.x))
	if absf(dir.z) > 0.0001:
		t = minf(t, half.z / absf(dir.z))
	return 0.0 if t == INF else t

func _sun_direction(main: Node3D, dn: DayNight) -> Vector3:
	if dn != null and dn.has_method("sun_direction"):
		var d: Vector3 = dn.sun_direction()
		if d.length() > 0.01:
			return d.normalized()
	var sun := _find_sun(main)
	if sun != null:
		return sun.global_transform.basis.z.normalized()
	return Vector3.UP

func _find_sun(n: Node) -> DirectionalLight3D:
	if n is DirectionalLight3D and n.visible:
		return n as DirectionalLight3D
	for c in n.get_children():
		var s := _find_sun(c)
		if s != null:
			return s
	return null

func _mean_lum(img: Image) -> float:
	var w := img.get_width()
	var h := img.get_height()
	if w <= 0 or h <= 0:
		return 0.0
	var total := 0.0
	var n := 0
	for y in range(0, h, 8):
		for x in range(0, w, 8):
			var c := img.get_pixel(x, y)
			total += c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			n += 1
	return total / maxf(1.0, float(n))
