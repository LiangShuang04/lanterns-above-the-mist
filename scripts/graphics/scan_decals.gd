class_name ScanDecals
extends Node3D
## Wall-streak decals: moss and water streaks on vertical stone faces, drawn with Godot's
## built-in Decal node over the CC0 "Leaking" scans.
##
## Frozen interface:
##   ScanDecals.wall_streaks(parent, walls, seed_value, max_count := 24) -> Node3D
## where every wall is {"transform": Transform3D (centre of a vertical face, its +Z is the
## outward normal), "size": Vector2 (width, height)}. Returns a "ScanDecals" Node3D holding
## the Decal children, or null when no scan texture is fetched, no wall is usable or nothing
## fits under max_count — then nothing is added to the parent. Deterministic for a seed: the
## same walls and seed give the same streaks. Calling it again replaces an existing
## "ScanDecals" child of the parent (no orphans); the caller owns the returned node.
##
## Textures: res://assets/polyhaven/decals/<id>/<id>_1K-PNG_Color.png (alpha = opacity) and
## <id>_1K-PNG_NormalGL.png for the ids in IDS, fetched by tools/fetch_assets.py. Missing
## files fall back silently (one push_warning per session, like ScanLibrary); an id whose
## colour file is present but whose normal map is not still works, without the normal map.
## set_root() points the loader at another directory (tests only).
##
## Cost: each Decal carries the built-in distance fade (FADE_BEGIN..FADE_BEGIN +
## FADE_LENGTH metres) and the container hides streaks past GATE metres, so far streaks are
## never pushed to the renderer; the per-frame gate loop is a few distance checks.

const IDS := ["Leaking012A", "Leaking016A", "Leaking019C"]
const DEFAULT_ROOT := "res://assets/polyhaven/decals"
const COLOR_FILE := "%s_1K-PNG_Color.png"
const NORMAL_FILE := "%s_1K-PNG_NormalGL.png"

## How many streaks a wall gets, and the sizes they may take (metres).
const STREAKS_PER_SQM := 0.30
const MAX_PER_WALL := 4
const MIN_WALL := Vector2(0.6, 0.9)
const STREAK_MIN := Vector2(0.6, 1.0)
const STREAK_MAX := Vector2(1.6, 2.8)
const EDGE_MARGIN := 0.04
const ROLL_MAX := 0.12

## Decal projection: the box straddles the face, DEPTH deep, so the streak lands on the
## wall whatever side the engine projects from (verified on 4.8 with a pixel probe).
const DEPTH := 0.6
const EDGE_FADE := 0.15
const NORMAL_FADE := 0.5

## Distance fade: full opacity to FADE_BEGIN, gone by FADE_END; the visibility gate sits
## past FADE_END so nothing pops.
const FADE_BEGIN := 28.0
const FADE_LENGTH := 12.0
const FADE_END := FADE_BEGIN + FADE_LENGTH
const GATE := FADE_END + 2.0

const MOSS_CHANCE := 0.3
const MOSS_TINT := Color(0.80, 0.94, 0.74)
const GREY_MIN := 0.85
const ALPHA_MIN := 0.6
const ALPHA_MAX := 0.95

static var root := DEFAULT_ROOT
static var _tex_cache: Dictionary = {}
static var _warned := false

## Points the texture root at another directory (tests only; production keeps DEFAULT_ROOT).
static func set_root(dir: String) -> void:
	root = dir
	_tex_cache = {}

## Places deterministic moss/water streak decals on vertical wall faces under parent.
## walls: Dictionaries {"transform": Transform3D, "size": Vector2} in the parent's space;
## malformed entries and walls below MIN_WALL are skipped. Returns the container node, or
## null when there is nothing to place (nothing is added then).
static func wall_streaks(parent: Node3D, walls: Array, seed_value: int, max_count := 24) -> Node3D:
	var texs := _textures()
	if texs.is_empty():
		if not _warned:
			_warned = true
			push_warning("ScanDecals: no decal textures under %s (run tools/fetch_assets.py)" % root)
		return null
	var old := parent.get_node_or_null("ScanDecals")
	if old != null:
		parent.remove_child(old)
		old.free()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var node := ScanDecals.new()
	node.name = "ScanDecals"
	parent.add_child(node)
	var placed := 0
	for wall in walls:
		if placed >= max_count:
			break
		if not (wall is Dictionary):
			continue
		var w: Dictionary = wall
		var xf: Variant = w.get("transform", null)
		var sz: Variant = w.get("size", null)
		if not (xf is Transform3D) or not (sz is Vector2):
			continue
		var size: Vector2 = sz
		if size.x < MIN_WALL.x or size.y < MIN_WALL.y:
			continue
		var room := maxi(0, max_count - placed)
		var count := clampi(roundi(size.x * size.y * STREAKS_PER_SQM * rng.randf_range(0.7, 1.3)), 0, mini(MAX_PER_WALL, room))
		for k in count:
			var tex: Dictionary = texs[rng.randi_range(0, texs.size() - 1)]
			var sw := clampf(rng.randf_range(STREAK_MIN.x, STREAK_MAX.x), STREAK_MIN.x, size.x - 2.0 * EDGE_MARGIN)
			var sh := clampf(rng.randf_range(STREAK_MIN.y, STREAK_MAX.y), STREAK_MIN.y, size.y - 2.0 * EDGE_MARGIN)
			var mx := (size.x - sw) * 0.5 - EDGE_MARGIN
			var my := (size.y - sh) * 0.5 - EDGE_MARGIN
			var local := Transform3D(
				Basis(Vector3.FORWARD, rng.randf_range(-ROLL_MAX, ROLL_MAX)),
				Vector3(rng.randf_range(-mx, mx), rng.randf_range(-my, my), 0.0))
			var d := Decal.new()
			d.name = "Streak%02d" % placed
			d.size = Vector3(sw, sh, DEPTH)
			d.texture_albedo = tex["color"]
			var nor: Texture2D = tex["normal"]
			if nor != null:
				d.texture_normal = nor
			d.upper_fade = EDGE_FADE
			d.lower_fade = EDGE_FADE
			d.normal_fade = NORMAL_FADE
			d.distance_fade_enabled = true
			d.distance_fade_begin = FADE_BEGIN
			d.distance_fade_length = FADE_LENGTH
			var tint: Color = MOSS_TINT if rng.randf() < MOSS_CHANCE else Color.WHITE
			var g := rng.randf_range(GREY_MIN, 1.0)
			d.modulate = Color(tint.r * g, tint.g * g, tint.b * g, rng.randf_range(ALPHA_MIN, ALPHA_MAX))
			d.transform = (xf as Transform3D) * local
			node.add_child(d)
			placed += 1
	if placed == 0:
		node.free()
		return null
	return node

## The usable streak textures: one {"id", "color", "normal"} per id with a readable colour
## file (the normal map is optional). Cached per root; empty when nothing is fetched.
static func _textures() -> Array:
	if _tex_cache.has(root):
		return _tex_cache[root]
	var out: Array = []
	for id in IDS:
		var dir := root.path_join(id)
		var color := _load_png(dir.path_join(COLOR_FILE % id))
		if color == null:
			continue
		var normal := _load_png(dir.path_join(NORMAL_FILE % id))
		out.append({"id": id, "color": color, "normal": normal})
	_tex_cache[root] = out
	return out

static func _load_png(path: String) -> ImageTexture:
	if ResourceLoader.exists(path):
		var t := ResourceLoader.load(path) as Texture2D
		if t != null:
			return t
	if FileAccess.file_exists(path):
		# A half-written (zero-byte) file is rejected here so the image loader stays quiet.
		var f := FileAccess.open(path, FileAccess.READ)
		var whole := f != null and f.get_length() > 0.0
		f = null
		if whole:
			var img := Image.load_from_file(path)
			if img != null and not img.is_empty():
				return ImageTexture.create_from_image(img)
	return null

# ---------------------------------------------------------------- distance gate

func _process(_delta: float) -> void:
	var vp := get_viewport()
	if vp == null:
		return
	var cam := vp.get_camera_3d()
	if cam == null:
		return
	_gate_from(cam.global_transform.origin)

## Hides every streak further than GATE metres from cam_pos and shows the near ones: past
## the built-in distance fade they would otherwise still run the decal pass every frame.
func _gate_from(cam_pos: Vector3) -> void:
	var gate_sq := GATE * GATE
	for c in get_children():
		var d := c as Decal
		if d != null:
			d.visible = d.global_transform.origin.distance_squared_to(cam_pos) < gate_sq