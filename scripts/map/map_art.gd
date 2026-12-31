class_name MapArt
## The look shared by the minimap and the full map: the terrain baked once into a texture,
## the marker glyphs (unit polygons built once, drawn through draw_set_transform so drawing
## allocates nothing), the fog texture, fonts and the two shaders.

const SIZE := 256   # terrain texture: 0.5 m per texel over the ±64 m map

## Ink and dust: the palette both maps are tinted to.
const INK := Color(0.23, 0.17, 0.11)
const PAPER := Color(0.91, 0.85, 0.71)
const RED_INK := Color(0.52, 0.14, 0.08)
const OUTLINE := Color(0.05, 0.04, 0.03, 0.9)

static var _glyphs := {}       # glyph -> [fill polygon, closed outline]
static var _serif: SystemFont
static var _hand: FontVariation
static var _caps: FontVariation

## Half-float RGBA. R = sun shade (light from the north-west), G = height (-3..3 m to 0..1), B = ground tone
## from Terrain3D's colour map (the baked contact shade around ruins), A = 1. Made once.
static func bake_terrain(terrain: Terrain3D) -> ImageTexture:
	var img := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGBAH)  # half floats: smooth contours
	var step := MapData.HALF * 2.0 / SIZE
	# Terrain3D's heights live on a 1 m vertex grid: read those, interpolate the rest here
	# (reading between vertices snaps, which made the contours stair-step)
	var gn := int(MapData.HALF * 2.0) + 3
	var grid := PackedFloat32Array()
	grid.resize(gn * gn)
	var data: Terrain3DData = terrain.data if terrain else null
	for z in gn:
		for x in gn:
			var v := data.get_height(Vector3(x - 1 - MapData.HALF, 0.0, z - 1 - MapData.HALF)) if data else 0.0
			grid[z * gn + x] = v if is_finite(v) else 0.0
	var h := PackedFloat32Array()
	h.resize((SIZE + 2) * (SIZE + 2))
	for y in SIZE + 2:
		for x in SIZE + 2:
			var gx := clampf((x - 0.5) * step + 1.0, 0.0, gn - 1.001)
			var gz := clampf((y - 0.5) * step + 1.0, 0.0, gn - 1.001)
			var ix := int(gx)
			var iz := int(gz)
			var fx := gx - ix
			var fz := gz - iz
			var i0 := iz * gn + ix
			h[y * (SIZE + 2) + x] = lerpf(lerpf(grid[i0], grid[i0 + 1], fx), lerpf(grid[i0 + gn], grid[i0 + gn + 1], fx), fz)
	var sun := Vector3(-0.55, 0.62, -0.55).normalized()
	for y in SIZE:
		for x in SIZE:
			var i := (y + 1) * (SIZE + 2) + x + 1
			var dx := (h[i + 1] - h[i - 1]) / (2.0 * step)
			var dz := (h[i + SIZE + 2] - h[i - SIZE - 2]) / (2.0 * step)
			var n := Vector3(-dx * 2.5, 1.0, -dz * 2.5).normalized()
			var shade := clampf(0.5 + (n.dot(sun) - sun.y) * 1.6, 0.0, 1.0)
			var tone := 1.0
			if data and (x & 1) == 0 and (y & 1) == 0:
				var c := data.get_pixel(Terrain3DRegion.TYPE_COLOR, Vector3((x + 0.5) * step - MapData.HALF, 0, (y + 0.5) * step - MapData.HALF))
				tone = clampf(c.get_luminance() if is_finite(c.r) else 1.0, 0.0, 1.0)
			elif (x & 1) == 1:
				tone = img.get_pixel(x - 1, y).b
			else:
				tone = img.get_pixel(x, y - 1).b
			img.set_pixel(x, y, Color(shade, clampf((h[i] + 3.0) / 6.0, 0.0, 1.0), tone, 1.0))
	return ImageTexture.create_from_image(img)

## The fog grid as an L8 image (one texel per cell, 255 = seen).
static func fog_image(cells: PackedByteArray) -> Image:
	var n := MapData.FOG_N
	var img := Image.create_empty(n, n, false, Image.FORMAT_L8)
	write_fog(img, cells)
	return img

static func write_fog(img: Image, cells: PackedByteArray) -> void:
	var n := MapData.FOG_N
	for y in n:
		for x in n:
			img.set_pixel(x, y, Color.WHITE if cells[y * n + x] != 0 else Color.BLACK)

static var _color_cache := {}       # type -> {base: Color, color: Color}
static var _options_checked := false
static var _options: Script

## Every marker colour, through GameOptions.marker_color when that global class exists
## (colour-blind safe markers), once per type (cached).
static func color_of(data: MapData, type: String) -> Color:
	var base: Color = data.types.get(type, {}).get("color", Color.WHITE)
	var hit: Dictionary = _color_cache.get(type, {})
	if not hit.is_empty() and hit.base == base:
		return hit.color
	var col := base
	var opt := _game_options()
	if opt:
		col = opt.call("marker_color", base)
	_color_cache[type] = {"base": base, "color": col}
	return col

static func _game_options() -> Script:
	if not _options_checked:
		_options_checked = true
		for c in ProjectSettings.get_global_class_list():
			if str(c.get("class", "")) == "GameOptions":
				var s = load(str(c.get("path", "")))
				if s is Script and s.get_script_method_list().any(func(m): return str(m.get("name", "")) == "marker_color"):
					_options = s
				break
	return _options

static func glyph_of(data: MapData, type: String) -> String:
	return data.types.get(type, {}).get("glyph", "square")

## Draws a glyph of radius `r` px at `at`. Outline width in px. The fill is a mesh built
## once per glyph (no triangulation per draw), tinted through draw_mesh's modulate; the
## brush details of each glyph (eyes, fang gaps, engraved lines) are prebuilt command lists,
## so drawing still allocates nothing.
static func draw_glyph(ci: CanvasItem, glyph: String, at: Vector2, r: float, fill: Color, outline := OUTLINE, width := 1.4, angle := 0.0) -> void:
	if _glyphs.is_empty():
		_build_glyphs()
	var g: Array = _glyphs.get(glyph, _glyphs["square"])
	ci.draw_set_transform(at, angle, Vector2(r, r))
	if outline.a > 0.0:
		ci.draw_polyline(g[1], outline, width * 2.0 / r, true)
	ci.draw_mesh(g[2], null, Transform2D.IDENTITY, fill)
	var det: Array = g[3]
	for i in det.size():
		var d: Array = det[i]
		var col := outline if int(d[4]) == 0 else fill
		match int(d[0]):
			0: ci.draw_circle(d[1], float(d[2]), col)
			1: ci.draw_line(d[1], d[2], col, float(d[3]))
			2: ci.draw_colored_polygon(d[1], col)
	ci.draw_set_transform(Vector2.ZERO)

## An arrow on the rim of the minimap, pointing out along `angle` (0 = up).
static func draw_rim_arrow(ci: CanvasItem, at: Vector2, angle: float, r: float, fill: Color) -> void:
	draw_glyph(ci, "chevron", at, r, fill, OUTLINE, 1.2, angle)

## Detail commands for draw_glyph: [kind, a, b, width, colour] — kind 0 = circle(a, b),
## 1 = line(a, b, width), 2 = colored polygon(a); colour 0 = the outline, 1 = the fill.
## Built once with the glyphs, so drawing never allocates.
static func _dot(at: Vector2, r: float, col := 0) -> Array:
	return [0, at, r, 0.0, col]

static func _stroke(a: Vector2, b: Vector2, w: float, col := 0) -> Array:
	return [1, a, b, w, col]

static func _patch(pts: PackedVector2Array, col := 0) -> Array:
	return [2, pts, 0.0, 0.0, col]

## The glyphs: bold ink-brush silhouettes in unit space (-y is up), readable at 12-20 px.
## The old plain shapes stay as fallbacks for unknown types; the cultivation set below is
## what data/map_markers.json points at, one distinct silhouette per marker type.
static func _build_glyphs() -> void:
	var add := func(name: String, pts: PackedVector2Array, det := []) -> void:
		var closed := pts.duplicate()
		closed.append(pts[0])
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = pts
		arrays[Mesh.ARRAY_INDEX] = Geometry2D.triangulate_polygon(pts)
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		_glyphs[name] = [pts, closed, mesh, det]
	# --- fallbacks
	add.call("triangle", PackedVector2Array([Vector2(0, -1), Vector2(0.78, 0.75), Vector2(0, 0.42), Vector2(-0.78, 0.75)]))
	add.call("chevron", PackedVector2Array([Vector2(0, -1), Vector2(0.9, 0.6), Vector2(0, 0.15), Vector2(-0.9, 0.6)]))
	add.call("square", PackedVector2Array([Vector2(-0.72, -0.72), Vector2(0.72, -0.72), Vector2(0.72, 0.72), Vector2(-0.72, 0.72)]))
	add.call("diamond", PackedVector2Array([Vector2(0, -1), Vector2(0.85, 0), Vector2(0, 1), Vector2(-0.85, 0)]))
	var w := 0.3
	add.call("cross", PackedVector2Array([Vector2(-w, -1), Vector2(w, -1), Vector2(w, -0.45), Vector2(0.75, -0.45), Vector2(0.75, 0.1), Vector2(w, 0.1), Vector2(w, 1), Vector2(-w, 1), Vector2(-w, 0.1), Vector2(-0.75, 0.1), Vector2(-0.75, -0.45), Vector2(-w, -0.45)]))
	var star := PackedVector2Array()
	for i in 10:
		var a := -PI / 2 + i * PI / 5
		star.append(Vector2(cos(a), sin(a)) * (1.0 if i % 2 == 0 else 0.45))
	add.call("star", star)
	var drop := PackedVector2Array([Vector2(0, -1)])
	for i in range(-40, 221, 20):
		var a := deg_to_rad(float(i))
		drop.append(Vector2(0, 0.3) + Vector2(cos(a), sin(a)) * 0.62)
	add.call("drop", drop)
	var flame := PackedVector2Array([Vector2(0.1, -1.0), Vector2(0.5, -0.4)])
	for i in range(-20, 201, 20):
		var a := deg_to_rad(float(i))
		flame.append(Vector2(0, 0.35) + Vector2(cos(a), sin(a)) * 0.6)
	flame.append_array(PackedVector2Array([Vector2(-0.5, -0.25), Vector2(-0.2, -0.55)]))
	add.call("flame", flame)
	var gear := PackedVector2Array()
	for i in 32:
		var a := i * TAU / 32.0
		gear.append(Vector2(cos(a), sin(a)) * (1.0 if (i / 2) % 2 == 0 else 0.7))
	add.call("gear", gear, [_dot(Vector2.ZERO, 0.3)])
	var skull := PackedVector2Array()
	for i in range(150, 391, 15):
		var a := deg_to_rad(float(i))
		skull.append(Vector2(0, -0.2) + Vector2(cos(a), sin(a)) * 0.82)
	skull.append_array(PackedVector2Array([Vector2(0.45, 0.55), Vector2(0.45, 0.95), Vector2(-0.45, 0.95), Vector2(-0.45, 0.55)]))
	add.call("skull", skull, [_dot(Vector2(-0.33, -0.18), 0.22), _dot(Vector2(0.33, -0.18), 0.22)])
	# --- the cultivation set: one distinct silhouette per marker type
	# Ancient ruin: a collapsed wall, jagged parapet, one crack
	add.call("ruin", PackedVector2Array([Vector2(-0.85, 0.9), Vector2(-0.85, -0.2), Vector2(-0.55, -0.55), Vector2(-0.35, -0.15), Vector2(-0.1, -0.75), Vector2(0.15, -0.35), Vector2(0.4, -0.9), Vector2(0.6, -0.45), Vector2(0.85, -0.2), Vector2(0.85, 0.9)]), [_stroke(Vector2(-0.25, 0.85), Vector2(-0.08, 0.0), 0.1)])
	# Wrecked cart: cargo bed, two wheels, a shaft reaching out
	add.call("cart", PackedVector2Array([Vector2(-0.85, -0.45), Vector2(0.35, -0.45), Vector2(0.95, -0.15), Vector2(0.95, 0.0), Vector2(0.38, 0.05), Vector2(0.38, 0.15), Vector2(-0.85, 0.15)]), [_dot(Vector2(-0.5, 0.42), 0.26), _dot(Vector2(0.1, 0.42), 0.26)])
	# Supply cache: a lidded jar with two bands
	add.call("jar", PackedVector2Array([Vector2(-0.34, -0.9), Vector2(0.34, -0.9), Vector2(0.34, -0.72), Vector2(0.3, -0.7), Vector2(0.45, -0.4), Vector2(0.62, 0.15), Vector2(0.42, 0.8), Vector2(-0.42, 0.8), Vector2(-0.62, 0.15), Vector2(-0.45, -0.4), Vector2(-0.3, -0.7), Vector2(-0.34, -0.72)]), [_stroke(Vector2(-0.42, -0.42), Vector2(0.42, -0.42), 0.09), _stroke(Vector2(-0.58, 0.08), Vector2(0.58, 0.08), 0.09)])
	# Pilgrim road: a road band with three stepping stones
	add.call("road", PackedVector2Array([Vector2(-0.95, -0.3), Vector2(0.95, -0.3), Vector2(0.95, 0.3), Vector2(-0.95, 0.3)]), [_stroke(Vector2(-0.5, -0.5), Vector2(-0.5, 0.5), 0.12), _stroke(Vector2(0.0, -0.5), Vector2(0.0, 0.5), 0.12), _stroke(Vector2(0.5, -0.5), Vector2(0.5, 0.5), 0.12)])
	# Spirit herb: a sprout, three leaves on one stem
	add.call("herb", PackedVector2Array([Vector2(0.06, 0.98), Vector2(0.06, 0.3), Vector2(0.5, 0.1), Vector2(0.85, -0.3), Vector2(0.45, -0.15), Vector2(0.1, 0.05), Vector2(0.25, -0.4), Vector2(0.12, -0.8), Vector2(0.0, -1.0), Vector2(-0.12, -0.8), Vector2(-0.25, -0.4), Vector2(-0.1, 0.05), Vector2(-0.45, -0.15), Vector2(-0.85, -0.3), Vector2(-0.5, 0.1), Vector2(-0.06, 0.3), Vector2(-0.06, 0.98)]))
	# Spirit stone: a faceted crystal point
	add.call("crystal", PackedVector2Array([Vector2(0.0, -1.0), Vector2(0.42, -0.4), Vector2(0.3, 0.85), Vector2(-0.3, 0.85), Vector2(-0.42, -0.4)]), [_stroke(Vector2(0.0, -0.92), Vector2(0.0, 0.78), 0.07), _stroke(Vector2(-0.36, -0.28), Vector2(0.36, -0.28), 0.06)])
	# Note: a letter, scribbled lines, a folded corner
	add.call("scroll", PackedVector2Array([Vector2(-0.62, -0.85), Vector2(0.62, -0.85), Vector2(0.62, 0.85), Vector2(-0.62, 0.85)]), [_patch(PackedVector2Array([Vector2(0.62, -0.85), Vector2(0.34, -0.85), Vector2(0.62, -0.57)])), _stroke(Vector2(-0.4, -0.3), Vector2(0.4, -0.3), 0.08), _stroke(Vector2(-0.4, 0.0), Vector2(0.4, 0.0), 0.08), _stroke(Vector2(-0.4, 0.3), Vector2(0.22, 0.3), 0.08)])
	# Spirit beast: a bestial head, two ears, two fangs
	add.call("beast", PackedVector2Array([Vector2(-0.72, -0.98), Vector2(-0.38, -0.52), Vector2(0.0, -0.62), Vector2(0.38, -0.52), Vector2(0.72, -0.98), Vector2(0.6, -0.22), Vector2(0.42, 0.38), Vector2(0.3, 0.62), Vector2(0.24, 1.0), Vector2(0.08, 0.6), Vector2(0.0, 0.72), Vector2(-0.08, 0.6), Vector2(-0.24, 1.0), Vector2(-0.3, 0.62), Vector2(-0.42, 0.38), Vector2(-0.6, -0.22)]), [_dot(Vector2(-0.26, -0.16), 0.12), _dot(Vector2(0.26, -0.16), 0.12)])
	# Demonic cultivator: horns, slanted eyes, fangs
	add.call("demon", PackedVector2Array([Vector2(-0.88, -1.12), Vector2(-0.5, -0.5), Vector2(-0.28, -0.68), Vector2(0.28, -0.68), Vector2(0.5, -0.5), Vector2(0.88, -1.12), Vector2(0.56, -0.3), Vector2(0.5, 0.3), Vector2(0.34, 0.58), Vector2(0.26, 0.98), Vector2(0.1, 0.6), Vector2(0.0, 0.72), Vector2(-0.1, 0.6), Vector2(-0.26, 0.98), Vector2(-0.34, 0.58), Vector2(-0.5, 0.3), Vector2(-0.56, -0.3)]), [_stroke(Vector2(-0.38, -0.24), Vector2(-0.12, -0.1), 0.1), _stroke(Vector2(0.38, -0.24), Vector2(0.12, -0.1), 0.1)])
	# Quest: a brush exclamation — the dot is an outlined fill circle
	add.call("exclaim", PackedVector2Array([Vector2(-0.17, -0.95), Vector2(0.17, -0.95), Vector2(0.1, 0.28), Vector2(-0.1, 0.28)]), [_dot(Vector2(0, 0.66), 0.27), _dot(Vector2(0, 0.66), 0.18, 1)])
	# Alchemy furnace: a domed-lid pill cauldron, two ears, three legs
	add.call("cauldron", PackedVector2Array([Vector2(-0.98, -0.5), Vector2(-0.98, -0.98), Vector2(-0.74, -0.98), Vector2(-0.74, -0.62), Vector2(-0.4, -0.84), Vector2(0.0, -0.98), Vector2(0.4, -0.84), Vector2(0.74, -0.62), Vector2(0.74, -0.98), Vector2(0.98, -0.98), Vector2(0.98, -0.5), Vector2(0.8, -0.15), Vector2(0.62, 0.4), Vector2(0.55, 0.5), Vector2(0.6, 0.98), Vector2(0.36, 0.98), Vector2(0.32, 0.55), Vector2(0.13, 0.66), Vector2(0.13, 0.98), Vector2(-0.13, 0.98), Vector2(-0.13, 0.66), Vector2(-0.32, 0.55), Vector2(-0.36, 0.98), Vector2(-0.6, 0.98), Vector2(-0.55, 0.5), Vector2(-0.62, 0.4), Vector2(-0.8, -0.15)]))
	# Meditation spot: a lotus in bloom, five petals
	add.call("lotus", PackedVector2Array([Vector2(0.0, 0.85), Vector2(-0.3, 0.68), Vector2(-0.75, 0.35), Vector2(-0.92, -0.05), Vector2(-0.6, 0.15), Vector2(-0.42, 0.3), Vector2(-0.55, -0.2), Vector2(-0.52, -0.72), Vector2(-0.3, -0.35), Vector2(-0.16, -0.02), Vector2(-0.15, -0.55), Vector2(0.0, -1.02), Vector2(0.15, -0.55), Vector2(0.16, -0.02), Vector2(0.3, -0.35), Vector2(0.52, -0.72), Vector2(0.55, -0.2), Vector2(0.42, 0.3), Vector2(0.6, 0.15), Vector2(0.92, -0.05), Vector2(0.75, 0.35), Vector2(0.3, 0.68)]))
	# Fallen: a rounded spirit stele on a base, an engraved medallion
	var stele := PackedVector2Array([Vector2(-0.58, 0.95), Vector2(-0.58, 0.62), Vector2(-0.42, 0.62), Vector2(-0.42, -0.3)])
	for i in range(1, 11):
		var a := deg_to_rad(180.0 + float(i) * 18.0)
		stele.append(Vector2(0, -0.3) + Vector2(cos(a), sin(a)) * 0.42)
	stele.append_array(PackedVector2Array([Vector2(0.42, 0.62), Vector2(0.58, 0.62), Vector2(0.58, 0.95)]))
	add.call("stele", stele, [_dot(Vector2(0, -0.26), 0.13)])
	# Sect camp: a tent with a pennant, a dark entrance flap
	add.call("tent", PackedVector2Array([Vector2(-0.95, 0.85), Vector2(0.0, -0.8), Vector2(0.95, 0.85)]), [_patch(PackedVector2Array([Vector2(-0.26, 0.85), Vector2(0.0, 0.12), Vector2(0.26, 0.85)])), _stroke(Vector2(0.0, -0.8), Vector2(0.0, -1.12), 0.07), _patch(PackedVector2Array([Vector2(0.0, -1.12), Vector2(0.38, -0.98), Vector2(0.0, -0.86)]), 1)])
	# Waypoint: a map pin with a hole, the tip at the marked spot
	var pin := PackedVector2Array([Vector2(0, 0.92)])
	for i in 13:
		var a := deg_to_rad(151.0 + float(i) * 237.0 / 12.0)
		pin.append(Vector2(0, -0.32) + Vector2(cos(a), sin(a)) * 0.6)
	add.call("pin", pin, [_dot(Vector2(0, -0.32), 0.2)])
	# Shrine: a two-tier pagoda, upturned eaves, finial spire, dark doorway and window
	add.call("pagoda", PackedVector2Array([
		Vector2(0.0, -1.05), Vector2(0.06, -0.86), Vector2(0.36, -0.8), Vector2(0.62, -0.72),
		Vector2(0.3, -0.52), Vector2(0.26, -0.52), Vector2(0.26, -0.3), Vector2(0.9, -0.16),
		Vector2(0.48, 0.04), Vector2(0.36, 0.04), Vector2(0.36, 0.4), Vector2(0.76, 0.4),
		Vector2(0.76, 0.7), Vector2(-0.76, 0.7), Vector2(-0.76, 0.4), Vector2(-0.36, 0.4),
		Vector2(-0.36, 0.04), Vector2(-0.48, 0.04), Vector2(-0.9, -0.16), Vector2(-0.26, -0.3),
		Vector2(-0.26, -0.52), Vector2(-0.3, -0.52), Vector2(-0.62, -0.72), Vector2(-0.36, -0.8),
		Vector2(-0.06, -0.86)]), [_dot(Vector2(0, -0.41), 0.09), _dot(Vector2(0, 0.24), 0.15)])
	# Spirit spring: a stone basin with a rising jet and spray, two ripple dots
	add.call("spring", PackedVector2Array([
		Vector2(-0.9, 0.55), Vector2(-0.45, 0.62), Vector2(-0.22, 0.35), Vector2(-0.28, -0.1),
		Vector2(-0.18, -0.55), Vector2(-0.45, -0.95), Vector2(0.0, -0.78), Vector2(0.45, -0.95),
		Vector2(0.18, -0.55), Vector2(0.28, -0.1), Vector2(0.22, 0.35), Vector2(0.45, 0.62),
		Vector2(0.9, 0.55), Vector2(0.85, 0.82), Vector2(0.45, 1.0), Vector2(0.0, 1.05),
		Vector2(-0.45, 1.0), Vector2(-0.85, 0.82)]), [_dot(Vector2(-0.42, 0.8), 0.09), _dot(Vector2(0.42, 0.8), 0.09)])
	# Mist cave: a rough peak with a dark arched mouth
	add.call("cave", PackedVector2Array([
		Vector2(-1.0, 0.9), Vector2(-0.78, 0.15), Vector2(-0.46, -0.5), Vector2(-0.12, -0.98),
		Vector2(0.18, -0.72), Vector2(0.44, -0.56), Vector2(0.76, 0.1), Vector2(1.0, 0.9)]),
		[_patch(PackedVector2Array([Vector2(-0.3, 0.9), Vector2(-0.32, 0.22), Vector2(-0.16, 0.02), Vector2(0.14, 0.02), Vector2(0.32, 0.22), Vector2(0.3, 0.9)]))])
	# Sect site: a mountain gate, upturned lintel and stepped base, dark inner doorway
	add.call("sect", PackedVector2Array([
		Vector2(-1.0, -0.8), Vector2(-0.5, -0.55), Vector2(0.5, -0.55), Vector2(1.0, -0.8),
		Vector2(1.0, -0.42), Vector2(0.62, -0.32), Vector2(0.62, 0.55), Vector2(1.0, 0.62),
		Vector2(1.0, 0.95), Vector2(-1.0, 0.95), Vector2(-1.0, 0.62), Vector2(-0.62, 0.55),
		Vector2(-0.62, -0.32), Vector2(-1.0, -0.42)]),
		[_patch(PackedVector2Array([Vector2(-0.28, -0.18), Vector2(0.28, -0.18), Vector2(0.28, 0.55), Vector2(-0.28, 0.55)])),
		_stroke(Vector2(-0.55, 0.75), Vector2(0.55, 0.75), 0.07)])
	# Undiscovered place: a brushed question mark, filled dot below
	add.call("query", PackedVector2Array([
		Vector2(-0.55, -0.2), Vector2(-0.5, -0.62), Vector2(-0.18, -0.9), Vector2(0.22, -0.9),
		Vector2(0.55, -0.62), Vector2(0.58, -0.22), Vector2(0.35, 0.08), Vector2(0.12, 0.28),
		Vector2(0.1, 0.45), Vector2(-0.12, 0.45), Vector2(-0.14, 0.18), Vector2(0.1, -0.08),
		Vector2(0.3, -0.3), Vector2(0.28, -0.55), Vector2(0.08, -0.68), Vector2(-0.18, -0.68),
		Vector2(-0.35, -0.5), Vector2(-0.35, -0.2)]), [_dot(Vector2(0, 0.78), 0.2, 1)])
	# Rumour: a speech bubble with a tail and three dark dots
	add.call("rumor", PackedVector2Array([
		Vector2(-0.9, -0.7), Vector2(-0.7, -0.9), Vector2(0.7, -0.9), Vector2(0.9, -0.7),
		Vector2(0.9, 0.1), Vector2(0.7, 0.3), Vector2(-0.25, 0.3), Vector2(-0.65, 0.85),
		Vector2(-0.55, 0.3), Vector2(-0.7, 0.3), Vector2(-0.9, 0.1)]),
		[_dot(Vector2(-0.42, -0.3), 0.14), _dot(Vector2(0.0, -0.3), 0.14), _dot(Vector2(0.42, -0.3), 0.14)])

# ---------------------------------------------------------------- fonts

static func serif() -> SystemFont:
	if _serif == null:
		_serif = SystemFont.new()
		_serif.font_names = PackedStringArray(["Baskerville", "Georgia", "Palatino", "Times New Roman", "serif"])
		_serif.font_weight = 600
	return _serif

## Small caps-like spaced lettering for region names.
static func caps() -> FontVariation:
	if _caps == null:
		_caps = FontVariation.new()
		_caps.base_font = serif()
		_caps.spacing_glyph = 4
	return _caps

## The scribbled hand of the notes: a hand font if the system has one, slanted.
static func hand() -> FontVariation:
	if _hand == null:
		var f := SystemFont.new()
		f.font_names = PackedStringArray(["Bradley Hand", "Noteworthy", "Marker Felt", "Segoe Print", "Comic Sans MS", "cursive"])
		_hand = FontVariation.new()
		_hand.base_font = f
		_hand.variation_transform = Transform2D(Vector2(1, 0), Vector2(-0.12, 1), Vector2.ZERO)
	return _hand

# ---------------------------------------------------------------- shaders

const TRACK_GLSL := """
float track_z(float x) { return -9.0 + 12.0 * sin(x * 0.045) + 4.0 * sin(x * 0.11 + 1.0); }
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}
"""

## The round minimap ground: rotates with the heading, the player at the centre.
const MINI_SHADER := """
shader_type canvas_item;
uniform sampler2D terrain : filter_linear, repeat_disable;
uniform sampler2D fog : filter_linear, repeat_disable;
uniform vec2 player = vec2(0.0);
uniform float heading = 0.0;
uniform float range_m = 40.0;
""" + TRACK_GLSL + """
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float c = cos(heading), s = sin(heading);
	vec2 w = player + vec2(p.x * c - p.y * s, p.x * s + p.y * c) * range_m;
	vec2 uv = (w + 64.0) / 128.0;
	vec4 t = texture(terrain, clamp(uv, 0.0, 1.0));
	float inside = step(abs(w.x), 64.0) * step(abs(w.y), 64.0);
	float shade = mix(0.5, t.r, inside);
	vec3 dark = vec3(0.17, 0.145, 0.11), light = vec3(0.50, 0.43, 0.32);
	vec3 col = mix(dark, light, shade * 0.75 + 0.25 * mix(1.0, t.b, inside));
	col *= 0.93 + 0.07 * vnoise(w * 0.6);
	// gravel track: a pale band with dark edges
	float d = abs(w.y - track_z(w.x));
	col = mix(col, vec3(0.62, 0.57, 0.47), (1.0 - smoothstep(1.0, 1.6, d)) * 0.55);
	col = mix(col, vec3(0.12, 0.1, 0.08), (smoothstep(1.2, 1.5, d) - smoothstep(1.5, 1.9, d)) * 0.5);
	// 10 m grid, faint
	vec2 g = abs(fract(w / 10.0 + 0.5) - 0.5) * 10.0;
	col += vec3(0.03) * (1.0 - smoothstep(0.0, 0.25 * range_m / 40.0, min(g.x, g.y)));
	// unexplored ground: darker and colder
	float seen = texture(fog, clamp(uv, 0.0, 1.0)).r * inside;
	col = mix(col * vec3(0.42, 0.42, 0.46), col, smoothstep(0.25, 0.75, seen));
	// rim: inner shadow
	col *= 1.0 - 0.45 * smoothstep(0.7, 1.0, r);
	COLOR = vec4(col, 0.94 * (1.0 - smoothstep(0.985, 1.0, r)));
}
"""

## The paper map: terrain shading as ink washes, contours, the rail track, a grid, the burnt
## edge of the fog of war, paper grain and the creases of a folded sheet.
const PAPER_SHADER := """
shader_type canvas_item;
uniform sampler2D terrain : filter_linear, repeat_disable;
uniform sampler2D fog : filter_linear, repeat_disable;
uniform vec2 center = vec2(0.0);
uniform float ppm = 5.0;
uniform vec2 size = vec2(1200.0, 660.0);
""" + TRACK_GLSL + """
void fragment() {
	vec2 px = UV * size;
	vec2 w = center + (px - size * 0.5) / ppm;
	vec2 uv = (w + 64.0) / 128.0;
	vec4 t = texture(terrain, clamp(uv, 0.0, 1.0));
	float inside = step(abs(w.x), 64.0) * step(abs(w.y), 64.0);
	float grain = vnoise(px * 0.9) * 0.5 + vnoise(px * 0.23) * 0.35 + vnoise(px * 0.05) * 0.15;
	vec3 paper = vec3(0.90, 0.84, 0.70) * (0.93 + 0.1 * grain);
	vec3 ink = vec3(0.30, 0.22, 0.14);
	vec3 col = paper;
	// relief as a brown wash, darker in the lee of the dunes and in the contact shade
	float wash = (1.0 - t.r) * 0.55 + (1.0 - t.b) * 0.35;
	col = mix(col, col * vec3(0.72, 0.62, 0.48), clamp(wash, 0.0, 1.0) * inside);
	// contours every 0.35 m
	float hc = (t.g * 6.0 - 3.0) / 0.35;
	float cl = abs(fract(hc + 0.5) - 0.5) / max(fwidth(hc), 1e-4);
	col = mix(col, ink, (1.0 - min(cl, 1.0)) * 0.22 * inside);
	// 16 m grid
	vec2 g = abs(fract(w / 16.0 + 0.5) - 0.5) * 16.0 * ppm;
	col = mix(col, ink, (1.0 - smoothstep(0.0, 1.0, min(g.x, g.y))) * 0.12 * inside);
	// the rail: two rails and sleepers
	float d = w.y - track_z(w.x);
	float rails = 1.0 - smoothstep(0.0, 1.2 / ppm + 0.05, abs(abs(d) - 0.7));
	float ties = step(fract(w.x / 1.4), 0.3) * step(abs(d), 1.15) * smoothstep(5.0, 9.0, ppm);
	col = mix(col, vec3(0.62, 0.55, 0.44) * col, (1.0 - smoothstep(1.2, 2.0, abs(d))) * 0.6);
	col = mix(col, ink, max(rails, ties * 0.8) * 0.85);
	// beyond the edge of the survey: hatched blank paper, and a ruled frame
	float hatch = step(0.5, fract((px.x + px.y) / 7.0)) * 0.05;
	col = mix(col, paper * (0.88 - hatch), 1.0 - inside);
	vec2 e = abs(abs(w) - 64.0) * ppm;
	col = mix(col, ink, (1.0 - smoothstep(0.6, 1.6, min(e.x, e.y))) * step(abs(w.x), 64.5) * step(abs(w.y), 64.5) * 0.8);
	// fog of war: a sepia smudge with a burnt edge, ragged by noise
	float n = vnoise(w * 0.35) * 0.6 + vnoise(w * 1.3) * 0.4;
	float seen = texture(fog, clamp(uv + (n - 0.5) * 0.014, 0.0, 1.0)).r;
	float fogged = 1.0 - smoothstep(0.35, 0.6, seen);
	vec3 smudge = vec3(0.50, 0.43, 0.33) * (0.85 + 0.2 * vnoise(w * 0.12 + 7.0));
	col = mix(col, smudge, fogged * 0.92 * inside);
	float burn = smoothstep(0.2, 0.42, seen) * (1.0 - smoothstep(0.42, 0.6, seen));
	col = mix(col, vec3(0.26, 0.16, 0.08), burn * 0.55 * inside);
	// folds of the sheet (thirds across, half down) and a vignette
	float fx = abs(UV.x - 0.3333) * size.x, fx2 = abs(UV.x - 0.6667) * size.x, fy = abs(UV.y - 0.5) * size.y;
	float crease = 1.0 - smoothstep(0.0, 2.5, min(min(fx, fx2), fy));
	col *= 1.0 - crease * 0.10;
	col *= 1.0 - 0.04 * step(UV.x, 0.3333) + 0.03 * step(0.6667, UV.x) - 0.02 * step(0.5, UV.y);
	vec2 v = UV * 2.0 - 1.0;
	col *= 1.0 - 0.22 * smoothstep(0.55, 1.4, length(v * vec2(0.9, 1.1)));
	COLOR = vec4(col, 1.0);
}
"""

static func shader(code: String) -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = code
	var m := ShaderMaterial.new()
	m.shader = sh
	return m
