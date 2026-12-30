class_name TitleLogo
extends Control
## Original text logo for the game: a small seal mark, the title on stacked plates with an
## ink offset and a jade echo, a single rule and the subtitle. Reads the title and subtitle
## from UiTheme (data/ui_text.json keys game_title / game_subtitle).

var title := ""
var subtitle := ""
var ink := Color(0.97, 0.93, 0.82)
var gold := Color(0.90, 0.78, 0.48)
var jade := Color(0.32, 0.54, 0.46)
var deep := Color(0.02, 0.06, 0.07)
var seal := Color(0.66, 0.22, 0.15)

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(620, 290)
	refresh()

func refresh() -> void:
	title = UiTheme.game_title()
	subtitle = UiTheme.game_subtitle()
	queue_redraw()

func _draw() -> void:
	var font := UiTheme.font()
	draw_rect(Rect2(30, 20, 26, 26), seal)
	draw_rect(Rect2(34, 24, 18, 18), Color(gold, 0.9), false, 2.0)
	var lines := _lines(title.to_upper())
	var max_w := 560.0
	if lines.size() == 2:
		var s0 := _fit(font, lines[0], 98, max_w)
		var s1 := _fit(font, lines[1], 98, max_w)
		_plate(font, lines[0], Vector2(30, 136), s0, 4.0)
		_plate(font, lines[1], Vector2(30, 226), s1, 6.0)
	else:
		var sz := _fit(font, lines[0], 90, max_w)
		_plate(font, lines[0], Vector2(30, 188), sz, 5.0)
	draw_rect(Rect2(32, 246, 440, 2), Color(gold, 0.75))
	if subtitle != "":
		_spaced(font, subtitle, Vector2(32, 274), 16, UiTheme.TEXT, 1.4)

func _lines(text: String) -> Array:
	var words := text.split(" ", false)
	if words.size() <= 1 or text.length() <= 11:
		return [text]
	var best := 1
	var best_max := 999
	for i in range(1, words.size()):
		var a := " ".join(words.slice(0, i)).length()
		var b := " ".join(words.slice(i)).length()
		var m := maxi(a, b)
		if m < best_max:
			best_max = m
			best = i
	return [" ".join(words.slice(0, best)), " ".join(words.slice(best))]

func _fit(font: Font, text: String, want: int, width: float) -> int:
	var w := _measure(font, text, want, 5.0)
	if w <= width or w <= 0.0:
		return want
	return maxi(28, int(floor(want * width / w)))

func _measure(font: Font, text: String, size: int, tracking: float) -> float:
	var x := 0.0
	for i in text.length():
		x += font.get_string_size(text[i], HORIZONTAL_ALIGNMENT_LEFT, -1, size).x + tracking
	return maxf(0.0, x - tracking)

func _plate(font: Font, text: String, pos: Vector2, size: int, tracking: float) -> void:
	_spaced(font, text, pos + Vector2(5, 6), size, Color(deep, 0.85), tracking)
	_spaced(font, text, pos + Vector2(3, 4), size, Color(jade, 0.85), tracking)
	_spaced(font, text, pos, size, ink, tracking)

func _spaced(font: Font, text: String, pos: Vector2, size: int, color: Color, tracking: float) -> float:
	var x := pos.x
	for i in text.length():
		var ch := text[i]
		var w := font.get_string_size(ch, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		draw_string(font, Vector2(x, pos.y), ch, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
		x += w + tracking
	return x - pos.x
