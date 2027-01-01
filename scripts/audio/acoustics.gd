class_name Acoustics
extends Node
## Places sounds in the world: distance roll-off and dulling (the AudioStreamPlayer3D
## settings Sfx applies to every placed voice), occlusion by solid bodies (one raycast
## when a sound starts, at most four a second for held loops) and a reverb bed on the SFX
## bus that follows the place around the listener (open / enclosed / cave), measured with
## a few cheap rays at most twice a second and blended smoothly.

const MAX_UNIT_SIZE := 7.0  # caps the inverse-distance roll-off: 4 m -> 40 m drops 12.6 dB
const MAX_DISTANCE := 60.0
const FILTER_CUTOFF_HZ := 3500.0  # the low-pass Sfx puts on every placed voice
const FILTER_DB := -18.0
const NEAR_CUTOFF_HZ := 20000.0

const OCCLUSION_DB := -8.0  # a solid body between listener and source muffles by this
const OCCLUSION_MARGIN := 0.75  # hits this close to the source are the source, not a wall
const OCCLUSION_MASK := 0xFFFFFFFF
const OCCLUSION_BUS := &"SFX_Occluded"
const OCCLUSION_CUTOFF_HZ := 850.0  # low-pass on the occluded copy of the SFX bus
const LOOP_RECHECK := 0.25  # held loops re-raycast at most 4 times a second
const MAX_SKIPPED_BODIES := 8  # non-static bodies in a row a ray may pass through
const PLAYER_LOOKUP_INTERVAL := 0.5  # relooking for a lost player at most twice a second

const PROBE_INTERVAL := 0.5  # place reverb probes at most twice a second
const PROBE_DISTANCE := 10.0
const ROOF_CLOSE := 6.0
const FLOOR_CLOSE := 6.0
const BLEND_RATE := 2.8  # per second toward the place's reverb target

const WET := {"open": 0.02, "enclosed": 0.34, "cave": 0.6}
const ROOM := {"open": 0.25, "enclosed": 0.65, "cave": 0.92}
const DAMPING := {"open": 0.2, "enclosed": 0.5, "cave": 0.35}
const REVERB_EFFECT_NAME := "AcousticsReverb"

## Set to a finite Vector3 to override the listener (tests, tool scripts); INF = follow
## the camera, then the player.
var listener_point := Vector3.INF
var place := "open"
var wet := 0.02
var room_size := 0.25
var damping := 0.2
var target_place := "open"
var target_wet := 0.02
var target_room := 0.25
var target_damping := 0.2
var raycasts_occlusion := 0
var raycasts_probe := 0
var probes := 0
var _probe_wait := PROBE_INTERVAL
var _loops := {}
var _applied := Vector3(-1.0, -1.0, -1.0)
var _player: Node3D
var _player_retry_ms := 0

func _process(delta: float) -> void:
	step(delta)

## Distance roll-off used by placed voices (Godot's inverse-distance model) and the
## low-pass cutoff it reaches with distance. 40 m vs 4 m is at least 12 dB down for every
## reach Sfx uses, and duller.
static func distance_response(distance: float, unit_size: float, max_distance := MAX_DISTANCE, filter_hz := FILTER_CUTOFF_HZ) -> Dictionary:
	var u := maxf(unit_size, 0.001)
	if distance > max_distance:
		return {"db": -80.0, "cutoff": filter_hz}
	var gain := 1.0 / (1.0 + distance / u)
	var t := clampf((distance - u) / maxf(max_distance - u, 0.001), 0.0, 1.0)
	var cutoff := lerpf(NEAR_CUTOFF_HZ, filter_hz, sqrt(t))
	return {"db": linear_to_db(maxf(gain, 0.0001)), "cutoff": cutoff}

static func effective_unit_size(reach: float) -> float:
	return clampf(reach, 1.0, MAX_UNIT_SIZE)

static func wet_for(p: String) -> float:
	return float(WET.get(p, WET["open"]))

static func room_for(p: String) -> float:
	return float(ROOM.get(p, ROOM["open"]))

static func damping_for(p: String) -> float:
	return float(DAMPING.get(p, DAMPING["open"]))

## ---------------------------------------------------------------- listener

func listener_position() -> Vector3:
	if listener_point.is_finite():
		return listener_point
	if is_inside_tree():
		var cam := get_viewport().get_camera_3d()
		if cam != null:
			return cam.global_position
		var p := _player_node()
		if p != null:
			return p.global_position + Vector3.UP * 1.5
	return Vector3.ZERO

## The player node, cached; looked up again only when the cached one is gone, at most
## twice a second.
func _player_node() -> Node3D:
	if is_instance_valid(_player):
		return _player if _player.is_inside_tree() else null
	_player = null
	var now := Time.get_ticks_msec()
	if now < _player_retry_ms:
		return null
	_player_retry_ms = now + int(PLAYER_LOOKUP_INTERVAL * 1000.0)
	if not is_inside_tree():
		return null
	var tree := get_tree()
	var scene := tree.current_scene
	if scene != null:
		var p := scene.get_node_or_null("Player")
		if p is Node3D and (p as Node3D).is_inside_tree():
			_player = p as Node3D
			return _player
	var direct := tree.root.get_node_or_null("Player")
	if direct is Node3D and (direct as Node3D).is_inside_tree():
		_player = direct as Node3D
		return _player
	return null

func _space_state() -> PhysicsDirectSpaceState3D:
	if not is_inside_tree():
		return null
	var world := get_tree().root.world_3d
	return world.direct_space_state if world != null else null

func _excluded() -> Array[RID]:
	var out: Array[RID] = []
	if not is_inside_tree():
		return out
	var player := _player_node()
	if player is CollisionObject3D:
		out.append((player as CollisionObject3D).get_rid())
	return out

## ---------------------------------------------------------------- occlusion

## True when a solid body stands between the listener and a source at `at`.
func occluded(at: Vector3) -> bool:
	var space := _space_state()
	if space == null:
		return false
	return ray_blocked(listener_position(), at, space)

func ray_blocked(from: Vector3, to: Vector3, space: PhysicsDirectSpaceState3D) -> bool:
	var delta := to - from
	var dist := delta.length()
	if dist <= OCCLUSION_MARGIN:
		return false
	var result := _blocking_cast(from, to, space)
	raycasts_occlusion += int(result[1])
	var hit: Dictionary = result[0]
	if hit.is_empty():
		return false
	var hp: Vector3 = hit["position"]
	return from.distance_to(hp) < dist - OCCLUSION_MARGIN

## Only static bodies and terrain block sound; characters and loose bodies between the
## listener and the source are skipped (and do not count as walls for the place probe).
static func blocks_sound(collider: Object) -> bool:
	return collider is StaticBody3D or collider is Terrain3D

## Casts from `from` to `to`, passing through bodies that do not block sound. Returns
## [blocking hit or empty dictionary, rays cast].
func _blocking_cast(from: Vector3, to: Vector3, space: PhysicsDirectSpaceState3D) -> Array:
	var extra: Array[RID] = []
	var casts := 0
	for i in MAX_SKIPPED_BODIES:
		var q := PhysicsRayQueryParameters3D.create(from, to, OCCLUSION_MASK)
		var exclude := _excluded()
		exclude.append_array(extra)
		q.exclude = exclude
		q.collide_with_areas = false
		q.collide_with_bodies = true
		casts += 1
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			return [hit, casts]
		var collider = hit.get("collider")
		if blocks_sound(collider):
			return [hit, casts]
		if collider is CollisionObject3D:
			extra.append((collider as CollisionObject3D).get_rid())
		else:
			return [{}, casts]
	return [{}, casts]

## Lowers a placed voice by OCCLUSION_DB and routes it through the muffled SFX copy when a
## wall is in the way. `base_bus` is the event's own bus (only SFX is re-routed).
func apply_occlusion(player: AudioStreamPlayer3D, base_bus: StringName) -> bool:
	if not is_instance_valid(player):
		return false
	var blocked := occluded(player.global_position)
	player.volume_db = OCCLUSION_DB if blocked else 0.0
	player.bus = OCCLUSION_BUS if blocked and base_bus == &"SFX" else base_bus
	return blocked

func watch_loop(id: int, player: AudioStreamPlayer3D, base_bus: StringName) -> void:
	_loops[id] = {"player": player, "bus": base_bus, "wait": LOOP_RECHECK}

func unwatch_loop(id: int) -> void:
	_loops.erase(id)

func _recheck_loops(delta: float) -> void:
	for id in _loops.keys():
		var entry: Dictionary = _loops[id]
		var p = entry.get("player")
		if not is_instance_valid(p):
			_loops.erase(id)
			continue
		var wait := float(entry.get("wait", 0.0)) - delta
		if wait <= 0.0:
			wait += LOOP_RECHECK
			if wait <= 0.0:
				wait = LOOP_RECHECK
			var bus: StringName = entry.get("bus", &"SFX")
			apply_occlusion(p as AudioStreamPlayer3D, bus)
		entry["wait"] = wait

## ---------------------------------------------------------------- place reverb

## One probe around the listener: a handful of rays tell open, enclosed by walls or roof,
## or cave-like. Sets the blend targets and returns the place.
func probe() -> String:
	probes += 1
	var space := _space_state()
	if space == null:
		target_place = "open"
	else:
		var origin := listener_position()
		var walls := 0
		for dir in [Vector3.RIGHT, Vector3.LEFT, Vector3.FORWARD, Vector3.BACK]:
			if _probe_hit(origin, dir * PROBE_DISTANCE, space, PROBE_DISTANCE):
				walls += 1
		var roof := _probe_hit(origin, Vector3.UP * PROBE_DISTANCE, space, ROOF_CLOSE)
		var floor_hit := _probe_hit(origin, Vector3.DOWN * PROBE_DISTANCE, space, FLOOR_CLOSE)
		if roof and walls >= 4 and floor_hit:
			target_place = "cave"
		elif roof or walls >= 3:
			target_place = "enclosed"
		else:
			target_place = "open"
	target_wet = wet_for(target_place)
	target_room = room_for(target_place)
	target_damping = damping_for(target_place)
	return target_place

func _probe_hit(from: Vector3, offset: Vector3, space: PhysicsDirectSpaceState3D, max_dist: float) -> bool:
	var to := from + offset
	var result := _blocking_cast(from, to, space)
	raycasts_probe += int(result[1])
	var hit: Dictionary = result[0]
	if hit.is_empty():
		return false
	var hp: Vector3 = hit["position"]
	return from.distance_to(hp) <= max_dist + 0.001

func _blend(delta: float) -> void:
	var k := clampf(1.0 - exp(-BLEND_RATE * delta), 0.0, 1.0)
	wet = lerpf(wet, target_wet, k)
	room_size = lerpf(room_size, target_room, k)
	damping = lerpf(damping, target_damping, k)
	place = target_place if absf(wet - target_wet) < 0.02 else place
	var now := Vector3(wet, room_size, damping)
	if now.distance_to(_applied) > 0.0005:
		_apply_reverb()
		_applied = now

func _apply_reverb() -> void:
	var bus := AudioServer.get_bus_index("SFX")
	if bus < 0:
		return
	for i in AudioServer.get_bus_effect_count(bus):
		var fx := AudioServer.get_bus_effect(bus, i)
		if fx is AudioEffectReverb:
			var rv := fx as AudioEffectReverb
			rv.wet = wet
			rv.dry = 1.0 - wet * 0.25
			rv.room_size = room_size
			rv.damping = damping
			return

## ---------------------------------------------------------------- per frame

## One step of the acoustics system: held-loop occlusion rechecks, the twice-a-second
## place probe, and the smooth blend of the reverb toward its target.
func step(delta: float) -> void:
	_recheck_loops(delta)
	_probe_wait -= delta
	if _probe_wait <= 0.0:
		_probe_wait += PROBE_INTERVAL
		if _probe_wait <= 0.0:
			_probe_wait = PROBE_INTERVAL
		probe()
	_blend(delta)
