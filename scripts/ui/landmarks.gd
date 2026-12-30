class_name Landmarks
extends Node
## Where the named places are (data/landmarks.json: ruins {RuinNN: {name, description}},
## sites [{name, ruins[], description}]), placed on the world's Ruin* StaticBody3D nodes.
## Four times a second: works out the bearing of each site and of the nearest named ruins for
## the compass strip, and which site the player is in (within ENTER m of one of its ruins;
## left again past LEAVE m), emitting `entered(site)` / `left(site)`.

signal entered(site: String)
signal left(site: String)

const PATH := "res://data/landmarks.json"
const NAME_MAP_PATH := "res://data/name_map.json"
const ENTER := 10.0
const LEAVE := 14.0
const RUIN_RANGE := 28.0   # single named ruins show on the compass when this close
const RUIN_MARKS := 3
const TICK := 0.25

## A place on the compass: name, position (x, z), is_site.
class Mark:
	var name: String
	var old_name := ""
	var at: Vector2
	var site: bool
	var bearing := 0.0
	var dist := 0.0
	var ruins: Array[Vector2] = []

var player: Node3D
var sites: Array[Mark] = []
var ruins: Array[Mark] = []
var shown: Array[Mark] = []     # what the compass draws now (sites + nearest ruins)
var current := ""
## Old site/landmark/ruin name -> display name (data/name_map.json "sites"), same lookup MapData uses.
var site_names: Dictionary = {}
var _t := 0.0

## Reads the data and finds the ruins under `world` (its "Ruins" node). Returns false when
## there is nothing to place. Site and ruin names go through data/name_map.json "sites".
func setup(world: Node, who: Node3D, name_map_path := NAME_MAP_PATH) -> bool:
	player = who
	_read_name_map(name_map_path)
	var f := FileAccess.open(PATH, FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text()) if f else null
	var holder := world.get_node_or_null("Ruins")
	if not data is Dictionary or holder == null:
		return false
	var where := {}
	for body in holder.get_children():
		if body is Node3D:
			where[String(body.name)] = Vector2(body.global_position.x, body.global_position.z)
	var named: Dictionary = data.get("ruins", {}) if data.get("ruins") is Dictionary else {}
	for id in named:
		if where.has(id) and named[id] is Dictionary and str(named[id].get("name", "")) != "":
			var m := Mark.new()
			m.old_name = str(named[id].name)
			m.name = mapped_name(m.old_name)
			m.at = where[id]
			ruins.append(m)
	for s in data.get("sites", []):
		if not s is Dictionary or str(s.get("name", "")) == "":
			continue
		var m := Mark.new()
		m.old_name = str(s.name)
		m.name = mapped_name(m.old_name)
		m.site = true
		for id in s.get("ruins", []):
			if where.has(str(id)):
				m.ruins.append(where[str(id)])
				m.at += where[str(id)]
		if m.ruins.is_empty():
			continue
		m.at /= m.ruins.size()
		sites.append(m)
	return not (sites.is_empty() and ruins.is_empty())

## The display name for a site/landmark/ruin: data/name_map.json "sites", unknown unchanged.
func mapped_name(old_name: String) -> String:
	return str(site_names.get(old_name, old_name))

func _read_name_map(path: String) -> void:
	site_names.clear()
	if path == "":
		return
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return
	var data = JSON.parse_string(f.get_as_text())
	if data is Dictionary and data.get("sites") is Dictionary:
		for k in data.sites:
			site_names[str(k)] = str(data.sites[k])

## Re-reads the name map and renames the marks (also used by tests with a temporary file).
func reload_names(path := NAME_MAP_PATH) -> void:
	_read_name_map(path)
	_apply_names()

## Replaces the map in memory (old -> display) and renames the marks.
func set_name_map(map: Dictionary) -> void:
	site_names.clear()
	for k in map:
		site_names[str(k)] = str(map[k])
	_apply_names()

func _apply_names() -> void:
	for m in sites:
		m.name = mapped_name(m.old_name)
	for m in ruins:
		m.name = mapped_name(m.old_name)
	if current != "":
		for m in sites:
			if m.name == current or m.old_name == current:
				current = m.name
				break

func _process(delta: float) -> void:
	_t -= delta
	if _t <= 0.0:
		_t = TICK
		update()

## Bearings, distances, the marks to show and the site the player is in.
func update() -> void:
	if not is_instance_valid(player):
		return
	var p := Vector2(player.global_position.x, player.global_position.z)
	shown.clear()
	var inside := ""
	var inside_d := INF
	for m in sites:
		_measure(m, p)
		shown.append(m)
		var near := INF
		for r in m.ruins:
			near = minf(near, p.distance_to(r))
		var limit := LEAVE if m.name == current else ENTER
		if near < limit and near < inside_d:
			inside = m.name
			inside_d = near
	var close: Array[Mark] = []
	for m in ruins:
		_measure(m, p)
		if m.dist < RUIN_RANGE:
			close.append(m)
	close.sort_custom(func(a: Mark, b: Mark) -> bool: return a.dist < b.dist)
	shown.append_array(close.slice(0, RUIN_MARKS))
	if inside != current:
		var was := current
		current = inside
		if was != "":
			left.emit(was)
		if inside != "":
			entered.emit(inside)

static func _measure(m: Mark, p: Vector2) -> void:
	var d := m.at - p
	m.dist = d.length()
	m.bearing = atan2(d.x, -d.y)  # clockwise from north (-Z), like the compass heading
