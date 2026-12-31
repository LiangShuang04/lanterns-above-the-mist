class_name ScrollArt
## The ink-scroll look of the full map: title wording (from data/lore.json when it
## exists), vertical title lettering, the scroll shader and the red seal stamp.

const TITLE_FALLBACK := "Map of the Nine Mists"
const LORE_PATH := "res://data/lore.json"
const SHADER_PATH := "res://shaders/map_scroll.gdshader"

const ROLLER_W := 22.0
const SIDE_SILK := 6.0
const MOUNT_H := 18.0

const SEAL_RED := Color(0.66, 0.13, 0.09)
const SILK := Color(0.15, 0.235, 0.24)
const PAPER := Color(0.93, 0.87, 0.74)
const MIST := Color(0.86, 0.89, 0.86)

static var _shader: Shader

## The map's title: data/lore.json "title" when present and non-empty, else the fallback.
static func map_title(path := LORE_PATH) -> String:
	if FileAccess.file_exists(path):
		var f := FileAccess.open(path, FileAccess.READ)
		if f:
			var parsed: Variant = JSON.parse_string(f.get_as_text())
			return resolve_title(parsed)
	return TITLE_FALLBACK

static func resolve_title(lore: Variant) -> String:
	if lore is Dictionary:
		var t: Variant = lore.get("title", "")
		if t is String and not (t as String).strip_edges().is_empty():
			return (t as String).strip_edges()
	return TITLE_FALLBACK

## Stacks a title one whole word per line so it reads at a glance.
static func vertical_text(text: String) -> String:
	var words := text.replace("\t", " ").replace("\n", " ").strip_edges().split(" ", false)
	if words.is_empty():
		return text.strip_edges()
	return "\n".join(words)

static func scroll_material() -> ShaderMaterial:
	if _shader == null:
		_shader = load(SHADER_PATH) as Shader
	var m := ShaderMaterial.new()
	m.shader = _shader if _shader != null else MapArt.shader(MapArt.PAPER_SHADER).shader
	return m

static func draw_lair_seal(ci: CanvasItem, rect: Rect2, alpha := 0.94, kind := "king") -> void:
	var s := rect.size
	var p := rect.position
	var red := Color(SEAL_RED, alpha)
	var cut := Color(0.97, 0.93, 0.83, alpha * 0.94)
	var lw := maxf(1.3, s.x * 0.07)
	ci.draw_rect(rect, red)
	ci.draw_rect(rect.grow(-maxf(1.6, s.x * 0.07)), Color(SEAL_RED.darkened(0.35), alpha), false, maxf(1.0, s.x * 0.035))
	var inner := rect.grow(-maxf(3.2, s.x * 0.17))
	ci.draw_rect(inner, cut, false, lw * 0.45)
	var c := p + s * 0.5
	if kind == "ray":
		# swept manta wings and a whip tail carved in seal strokes
		var wl := Vector2(c.x - s.x * 0.30, c.y - s.y * 0.04)
		var wlm := Vector2(c.x - s.x * 0.11, c.y - s.y * 0.17)
		var wmid := Vector2(c.x, c.y - s.y * 0.06)
		var wrm := Vector2(c.x + s.x * 0.11, c.y - s.y * 0.17)
		var wr := Vector2(c.x + s.x * 0.30, c.y - s.y * 0.04)
		var wb := Vector2(c.x, c.y + s.y * 0.12)
		ci.draw_line(wl, wlm, cut, lw, true)
		ci.draw_line(wlm, wmid, cut, lw, true)
		ci.draw_line(wmid, wrm, cut, lw, true)
		ci.draw_line(wrm, wr, cut, lw, true)
		ci.draw_line(wl, wb, cut, lw * 0.9, true)
		ci.draw_line(wr, wb, cut, lw * 0.9, true)
		ci.draw_line(wb, Vector2(c.x + s.x * 0.04, c.y + s.y * 0.30), cut, lw * 0.7, true)
	elif kind == "antler":
		# branching antlers over a small crown
		ci.draw_line(Vector2(c.x - s.x * 0.10, c.y + s.y * 0.26), Vector2(c.x - s.x * 0.20, c.y - s.y * 0.24), cut, lw, true)
		ci.draw_line(Vector2(c.x + s.x * 0.10, c.y + s.y * 0.26), Vector2(c.x + s.x * 0.20, c.y - s.y * 0.24), cut, lw, true)
		ci.draw_line(Vector2(c.x - s.x * 0.16, c.y + s.y * 0.04), Vector2(c.x - s.x * 0.30, c.y - s.y * 0.02), cut, lw * 0.8, true)
		ci.draw_line(Vector2(c.x + s.x * 0.16, c.y + s.y * 0.04), Vector2(c.x + s.x * 0.30, c.y - s.y * 0.02), cut, lw * 0.8, true)
		ci.draw_line(Vector2(c.x - s.x * 0.18, c.y - s.y * 0.12), Vector2(c.x - s.x * 0.29, c.y - s.y * 0.20), cut, lw * 0.7, true)
		ci.draw_line(Vector2(c.x + s.x * 0.18, c.y - s.y * 0.12), Vector2(c.x + s.x * 0.29, c.y - s.y * 0.20), cut, lw * 0.7, true)
		ci.draw_line(Vector2(c.x - s.x * 0.08, c.y + s.y * 0.28), Vector2(c.x + s.x * 0.08, c.y + s.y * 0.28), cut, lw * 0.8, true)
	else:
		# three stacked bars and a vertical stroke: a beast-king tally mark
		for i in 3:
			var y := c.y - s.y * 0.17 + s.y * 0.17 * i
			ci.draw_line(Vector2(c.x - s.x * 0.21, y), Vector2(c.x + s.x * 0.21, y), cut, lw * 0.85, true)
		ci.draw_line(Vector2(c.x, c.y - s.y * 0.26), Vector2(c.x, c.y + s.y * 0.26), cut, lw * 0.85, true)

## A cinnabar seal stamp with carved seal-script strokes (drawn once by SealStamp).
static func draw_seal(ci: CanvasItem, rect: Rect2, alpha := 0.92) -> void:
	var s := rect.size
	var p := rect.position
	var red := Color(SEAL_RED, alpha)
	ci.draw_rect(rect, red)
	ci.draw_rect(rect.grow(-1.5), Color(SEAL_RED.darkened(0.35), alpha), false, 1.5)
	var cut := Color(0.97, 0.93, 0.83, alpha * 0.92)
	var lw := maxf(1.2, s.x * 0.032)
	var inner := rect.grow(-maxf(3.5, s.x * 0.075))
	ci.draw_rect(inner, cut, false, lw * 0.8)
	ci.draw_line(Vector2(p.x + s.x * 0.5, inner.position.y), Vector2(p.x + s.x * 0.5, inner.end.y), cut, lw)
	ci.draw_line(Vector2(inner.position.x, p.y + s.y * 0.5), Vector2(inner.end.x, p.y + s.y * 0.5), cut, lw)
	for i in 4:
		var cx := p.x + s.x * (0.275 if i % 2 == 0 else 0.725)
		var cy := p.y + s.y * (0.275 if i < 2 else 0.725)
		var r := s.x * 0.13
		ci.draw_line(Vector2(cx - r, cy - r * 0.55), Vector2(cx + r, cy - r * 0.55), cut, lw)
		ci.draw_line(Vector2(cx - r, cy + r * 0.2), Vector2(cx + r, cy + r * 0.2), cut, lw)
		ci.draw_line(Vector2(cx, cy - r * 0.85), Vector2(cx, cy + r * 0.85), cut, lw)
