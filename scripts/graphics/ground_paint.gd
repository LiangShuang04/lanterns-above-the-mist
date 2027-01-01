class_name GroundPaint
## Rich, blended mountain ground painted over Dressing.paint_ground(): forest floor, rock on
## steep slopes, mountain grass, damp mud in the low basins and old sect stone paving along
## the former track and around the ruins. Every layer falls back gracefully when its scan
## is missing (terrain.assets keeps only the layers world.gd could load).
## Every border between two layers is a wide band, metres across, broken up by edge and
## fringe noise, so soil and mud meet grass as soft, noisy transitions and never as hard
## 1 m blobs. install_quality() adds the preset hook for the far-plain background.

const SCAR_CENTRE := Vector2(110.0, 40.0)
const SCAR_RADIUS := 150.0

const LAYER_FOREST := 0
const LAYER_ROCK := 1
const LAYER_GRASS := 2
const LAYER_MUD := 3
const LAYER_PAVING := 4
const LAYER_NAMES := ["forest floor", "rocky", "grass", "mud", "paving"]

const SIZE := 128
const ORIGIN := -64
## The painted ground fades to the far plain's exact state (base layer, no overlay, white
## colour map, default control) over this many metres inside the 128 m square's edge, so
## the plain's grass colour and texture continue past the edge without a seam.
const EDGE_FADE := 7.0
const EDGE_PLAIN := 0.94
const EDGE_PLAIN_SCALE := 50.0

## Metres from the line where the old ring used to pass (kept for other teams).
static func scar_distance(p: Vector2) -> float:
	return absf(p.distance_to(SCAR_CENTRE) - SCAR_RADIUS)

## Terrain texture id for each logical layer, -1 when that scan is not loaded.
static func layer_slots(terrain: Terrain3D) -> PackedInt32Array:
	var slots := PackedInt32Array()
	slots.resize(LAYER_NAMES.size())
	slots.fill(-1)
	if terrain == null or terrain.assets == null:
		return slots
	var count := terrain.assets.get_texture_count()
	for i in count:
		var t := terrain.assets.get_texture_asset(i)
		if t == null:
			continue
		var logical := LAYER_NAMES.find(String(t.name))
		if logical >= 0:
			slots[logical] = i
	return slots

## Mean Rec.709 colour of a texture's image (sampled on a ~48x48 grid, so a 2k scan
## costs nothing), black when the texture is missing. Used to balance layer albedos by
## measurement instead of guesswork.
static func texture_mean_color(tex: Texture2D) -> Color:
	if tex == null:
		return Color.BLACK
	var img := tex.get_image()
	if img == null or img.is_empty():
		return Color.BLACK
	if img.is_compressed():
		img = img.duplicate()
		img.decompress()
	var step := maxi(1, int(float(img.get_width()) / 48.0))
	var sum := Color(0, 0, 0)
	var n := 0
	for y in range(0, img.get_height(), step):
		for x in range(0, img.get_width(), step):
			var c := img.get_pixel(x, y)
			sum += Color(c.r, c.g, c.b)
			n += 1
	if n == 0:
		return Color.BLACK
	return Color(sum.r / float(n), sum.g / float(n), sum.b / float(n))

## Mean Rec.709 luminance of a texture's image, 0.0 when the texture is missing.
static func texture_mean_luminance(tex: Texture2D) -> float:
	return texture_mean_color(tex).get_luminance()

static func paint(terrain: Terrain3D, rects: Array[Rect2]) -> void:
	_paint_box(terrain, rects, ORIGIN, ORIGIN + SIZE - 1, ORIGIN, ORIGIN + SIZE - 1)

## Repaints only the square around a point (e.g. the spirit spring basin after Scenery digs it).
static func paint_region(terrain: Terrain3D, rects: Array[Rect2], centre: Vector2, radius: float) -> void:
	var x0 := maxi(ORIGIN, floori(centre.x - radius))
	var x1 := mini(ORIGIN + SIZE - 1, ceili(centre.x + radius))
	var z0 := maxi(ORIGIN, floori(centre.y - radius))
	var z1 := mini(ORIGIN + SIZE - 1, ceili(centre.y + radius))
	if x1 < x0 or z1 < z0:
		return
	_paint_box(terrain, rects, x0, x1, z0, z1)

static func _paint_box(terrain: Terrain3D, rects: Array[Rect2], x0i: int, x1i: int, z0i: int, z1i: int) -> void:
	if terrain == null or terrain.data == null:
		return
	var slots := layer_slots(terrain)
	if slots[LAYER_FOREST] < 0:
		push_warning("GroundPaint: no forest floor texture asset; ground left as painted by Dressing")
		return
	var data := terrain.data
	var rock_ok := slots[LAYER_ROCK] >= 0
	var grass_ok := slots[LAYER_GRASS] >= 0
	var mud_ok := slots[LAYER_MUD] >= 0
	var paving_ok := slots[LAYER_PAVING] >= 0

	# Height field with a one-vertex border for the central-difference slope.
	var gw := x1i - x0i + 3
	var gh := z1i - z0i + 3
	var ground := PackedFloat32Array()
	ground.resize(gw * gh)
	for gz in gh:
		var wz := clampi(z0i - 1 + gz, ORIGIN, ORIGIN + SIZE - 1)
		for gx in gw:
			var wx := clampi(x0i - 1 + gx, ORIGIN, ORIGIN + SIZE - 1)
			ground[gz * gw + gx] = data.get_height(Vector3(wx, 0.0, wz))

	var rect_data := PackedFloat32Array()
	rect_data.resize(rects.size() * 4)
	for i in rects.size():
		var r: Rect2 = rects[i]
		rect_data[i * 4] = r.position.x
		rect_data[i * 4 + 1] = r.position.y
		rect_data[i * 4 + 2] = r.end.x
		rect_data[i * 4 + 3] = r.end.y
	var rect_count := rects.size()

	var n_edge := FastNoiseLite.new()
	n_edge.seed = 301
	n_edge.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n_edge.frequency = 0.09
	n_edge.fractal_octaves = 3
	var n_low := FastNoiseLite.new()
	n_low.seed = 302
	n_low.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n_low.frequency = 0.028
	n_low.fractal_octaves = 2
	var n_grass := FastNoiseLite.new()
	n_grass.seed = 303
	n_grass.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n_grass.frequency = 0.045
	n_grass.fractal_octaves = 3
	var n_col := FastNoiseLite.new()
	n_col.seed = 306
	n_col.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n_col.frequency = 0.05
	n_col.fractal_octaves = 2
	# Fine 1-3 m breakup noise: keeps every border from reading as a clean isoline.
	var n_fringe := FastNoiseLite.new()
	n_fringe.seed = 307
	n_fringe.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n_fringe.frequency = 0.31
	n_fringe.fractal_octaves = 2
	# Finer 2 m scatter for the mud shore: the leaf-litter edge breaks into scattered
	# flecks and islands instead of one continuous hard outline. 2 m is the finest the
	# 1 m control grid can carry, so it reads as scatter, not noise.
	var n_fine := FastNoiseLite.new()
	n_fine.seed = 308
	n_fine.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n_fine.frequency = 0.5
	n_fine.fractal_octaves = 2

	var track_lo := Dressing.TRACK_HALF - 0.55
	var track_hi := Dressing.TRACK_HALF + 0.55
	for wx in range(x0i, x1i + 1):
		var gx := wx - x0i + 1
		var track_z := Dressing.track_z(wx)
		for wz in range(z0i, z1i + 1):
			var gz := wz - z0i + 1
			var p := Vector3(wx, 0.0, wz)
			var h := ground[gz * gw + gx]
			var hx := ground[gz * gw + gx + 1] - ground[gz * gw + gx - 1]
			var hz := ground[(gz + 1) * gw + gx] - ground[(gz - 1) * gw + gx]
			var slope := 0.5 * sqrt(hx * hx + hz * hz)
			var ragged := n_edge.get_noise_2d(wx, wz)
			var nc := n_col.get_noise_2d(wx, wz)
			var fringe := n_fringe.get_noise_2d(wx, wz)
			var fine := n_fine.get_noise_2d(wx, wz)

			var w0 := 0.5 + 0.25 * nc
			var gn := n_grass.get_noise_2d(wx * 1.7 + 19.0, wz * 1.7 - 7.0)
			var w1 := 0.0
			if rock_ok:
				# Wide slope band (0.10-0.28) with edge + fringe breakup: rock creeps
				# onto flanks over metres instead of switching on at one contour.
				w1 = smoothstep(0.10, 0.28, slope + ragged * 0.05 + fringe * 0.035)
				w1 = maxf(w1, smoothstep(0.45, 0.65, gn) * 0.85)
			var w2 := 0.0
			if grass_ok:
				# Same midpoint as before (-0.05..0.45 -> 0.20), double the width,
				# plus fringe so the grass edge is ragged at the 1-3 m scale.
				w2 = smoothstep(-0.28, 0.68, gn + 0.25 * smoothstep(-0.5, 0.8, h) + fringe * 0.08) * (1.0 - w1)
			var w3 := 0.0
			if mud_ok:
				# Basin mud: the height window is +-0.50 m (was +-0.22) so damp ground
				# meets grass and forest floor over a wide, noisy shore instead of a blob.
				var thr := -0.35 + n_low.get_noise_2d(wx, wz) * 0.30
				w3 = (1.0 - smoothstep(thr - 0.50, thr + 0.50, h + ragged * 0.12 + fringe * 0.06)) * (1.0 - 0.85 * w1)
				# Scattered litter: the 2 m fine noise joins or erodes the shore only where
				# the weight is mid-band (4*w*(1-w)), so the leaf-litter edge breaks into
				# flecks and islands while deep basins stay solid mud.
				w3 = clampf(w3 + fine * 0.30 * (4.0 * w3 * (1.0 - w3)), 0.0, 1.0)
				w2 *= 1.0 - w3
			var w4 := 0.0
			if paving_ok:
				var track := 1.0 - smoothstep(track_lo, track_hi, absf(wz - track_z) + ragged * 0.6)
				w4 = track * 2.0
				if rect_count > 0:
					var near2 := 1000.0
					for i in rect_count:
						var j := i * 4
						if wx < rect_data[j] - 4.0 or wx > rect_data[j + 2] + 4.0 or wz < rect_data[j + 1] - 4.0 or wz > rect_data[j + 3] + 4.0:
							continue
						var qx := wx - clampf(wx, rect_data[j], rect_data[j + 2])
						var qz := wz - clampf(wz, rect_data[j + 1], rect_data[j + 3])
						near2 = minf(near2, qx * qx + qz * qz)
					if near2 < 16.0:
						w4 = maxf(w4, (1.0 - smoothstep(1.0, 3.2, sqrt(near2) + ragged * 0.5)) * 0.95)

			var edge_d := mini(mini(wx - ORIGIN, ORIGIN + SIZE - 1 - wx), mini(wz - ORIGIN, ORIGIN + SIZE - 1 - wz))
			var plain := 1.0 - smoothstep(0.0, EDGE_FADE, float(edge_d))
			if plain > 0.0:
				# Fade rock, grass overlap and mud out toward the edge: the outer ground is
				# the base layer alone, which is the same grass scan the far plain draws.
				var keep := 1.0 - plain
				w1 *= keep
				w2 *= keep
				w3 *= keep

			var first := 0
			var fw := w0
			var second := 0
			var sw := -1.0
			if w1 > fw:
				second = first
				sw = fw
				first = 1
				fw = w1
			elif w1 > sw:
				second = 1
				sw = w1
			if w2 > fw:
				second = first
				sw = fw
				first = 2
				fw = w2
			elif w2 > sw:
				second = 2
				sw = w2
			if w3 > fw:
				second = first
				sw = fw
				first = 3
				fw = w3
			elif w3 > sw:
				second = 3
				sw = w3
			if w4 > fw:
				second = first
				sw = fw
				first = 4
				fw = w4
			elif w4 > sw:
				second = 4
				sw = w4

			var edge_plain := plain >= EDGE_PLAIN and first != LAYER_PAVING
			if edge_plain:
				# Exact far-plain state: layer 0, no overlay, no rotation/scale modification
				# (raw control 0 is what the world background outside the regions reads).
				if slots[LAYER_FOREST] == 0:
					data.set_control(p, 0)
				else:
					data.set_control_base_id(p, slots[LAYER_FOREST])
					data.set_control_overlay_id(p, slots[LAYER_FOREST])
					data.set_control_blend(p, 0.0)
					data.set_control_angle(p, 0.0)
					data.set_control_scale(p, EDGE_PLAIN_SCALE)
			else:
				data.set_control_base_id(p, slots[first])
				if sw > 0.001:
					data.set_control_overlay_id(p, slots[second])
					data.set_control_blend(p, clampf(sw / (fw + sw), 0.0, 1.0))
				else:
					data.set_control_overlay_id(p, slots[first])
					data.set_control_blend(p, 0.0)
				var angle_keep := 1.0 - plain if first != LAYER_PAVING else 1.0
				data.set_control_angle(p, (ragged * 0.5 + 0.5) * 315.0 * angle_keep)
				data.set_control_scale(p, 30.0 + (gn * 0.5 + 0.5) * 50.0)

			var c := data.get_color(p)
			var tint_r := 0.94
			var tint_g := 0.99
			var tint_b := 0.93
			if first == LAYER_GRASS:
				tint_r = 0.90
				tint_g = 1.0
				tint_b = 0.88
			elif first == LAYER_MUD:
				# Damp grey-brown soil: lift the dark leaf-litter scan (~1.15x) without
				# warming it (r stays under g), so the mud reads damp and neutral, not
				# rust-red; the albedo itself is owned by world.gd's _terrain_textures().
				tint_r = 1.14
				tint_g = 1.19
				tint_b = 1.16
			elif first == LAYER_PAVING:
				tint_r = 0.97
				tint_g = 0.98
				tint_b = 0.97
			var nv := 0.93 + 0.07 * (nc * 0.5 + 0.5)
			var out_r := c.r * tint_r * nv
			var out_g := c.g * tint_g * nv
			var out_b := c.b * tint_b * nv
			if plain > 0.0 and first != LAYER_PAVING:
				# Match the far plain's colour map (white) exactly at the edge.
				out_r = lerpf(out_r, 1.0, plain)
				out_g = lerpf(out_g, 1.0, plain)
				out_b = lerpf(out_b, 1.0, plain)
			data.set_color(p, Color(clampf(out_r, 0.0, 1.0), clampf(out_g, 0.0, 1.0), clampf(out_b, 0.0, 1.0), c.a))


## Quality hook for the ground look. The soft borders above are baked data with no runtime
## cost; the far-plain NOISE background is the runtime part, and its noise octaves are the
## quality knob (low ends machines render the plain with coarser relief). Joins the
## "graphics_options" group so GraphicsPresets calls apply_preset() on every preset change;
## unknown option keys are ignored.
class Quality extends Node:
	var _terrain: Terrain3D

	func setup(t: Terrain3D) -> void:
		_terrain = t

	func apply_preset(preset: String, options: Dictionary) -> void:
		if _terrain == null or not is_instance_valid(_terrain):
			return
		var key := preset.to_lower()
		if key == "auto" or not ["low", "medium", "high", "ultra"].has(key):
			key = "high"
		var octaves := 4
		match key:
			"low":
				octaves = 2
			"medium":
				octaves = 3
		var material := _terrain.material
		if material == null:
			return
		material.set_shader_param("world_noise_max_octaves", octaves)
		if options.has("ground_noise_octaves"):
			var v: Variant = options["ground_noise_octaves"]
			if typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
				material.set_shader_param("world_noise_max_octaves", clampi(int(v), 0, 15))


## Adds the Quality node under the terrain and puts it in the "graphics_options" group.
static func install_quality(terrain: Terrain3D) -> Node:
	var q := Quality.new()
	q.name = "GroundQuality"
	q.setup(terrain)
	q.add_to_group("graphics_options")
	terrain.add_child(q)
	return q
