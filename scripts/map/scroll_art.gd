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

## Stacks the letters of a title top to bottom (spaces become a small gap).
static func vertical_text(text: String) -> String:
	var out := ""
	for i in text.length():
		var ch := text[i]
		if ch == " " or ch == "\t" or ch == "\n":
			if out != "" and not out.ends_with("\n\n"):
				out += "\n"
			continue
		if out != "" and not out.ends_with("\n"):
			out += "\n"
		out += ch
	return out.strip_edges()

static func scroll_material() -> ShaderMaterial:
	if _shader == null:
		_shader = load(SHADER_PATH) as Shader
	var m := ShaderMaterial.new()
	m.shader = _shader if _shader != null else MapArt.shader(MapArt.PAPER_SHADER).shader
	return m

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
