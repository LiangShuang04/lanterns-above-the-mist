extends SceneTree
## Map banner queue tests (story 004):
##   godot --headless --path . --script res://tests/test_map_banners.gd
## AC-1 only one of the FastTravel "ENTERING" / Discoveries "DISCOVERED" banners is ever
## visible, in either order, each with its own text and full duration (fixed-delta).
## AC-2 several requests show in order, none lost (cap documented on BannerQueue).
## AC-3 apply_state (save load) and a skipped travel do not error or jam the queue.
## AC-5 the queue does no per-frame work while idle.
## Uses its own user:// cfg files and deletes them afterwards.

const TEST_TRAVEL_CFG := "user://map_banners_travel_test.cfg"
const TEST_POI_CFG := "user://map_banners_poi_test.cfg"
const DT := 1.0 / 60.0
const TRAVEL_DURATION := 3.35
const DISCOVERY_DURATION := 3.55

var failures := 0

func check(cond: bool, what: String) -> void:
	if cond:
		print("PASS ", what)
	else:
		failures += 1
		print("FAIL ", what)

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("map banners test suite timed out")
		quit(1))

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _rm(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

func _poi(id: String, nm: String, kind := "sect") -> Discoveries.Poi:
	var p := Discoveries.Poi.new()
	p.id = id
	p.kind = kind
	p.name = nm
	p.discovered = true
	return p

func _tween_of(ft: FastTravel, disc: Discoveries) -> Tween:
	for owner in [ft, disc]:
		var tw = owner.get("_banner_tween")
		if tw is Tween and (tw as Tween).is_valid():
			return tw as Tween
	return null

func _owner_of(ft: FastTravel, disc: Discoveries, tw: Tween) -> Node:
	if ft.get("_banner_tween") == tw:
		return ft
	if disc.get("_banner_tween") == tw:
		return disc
	return null

func _both_visible(ft: FastTravel, disc: Discoveries) -> bool:
	return ft.banner != null and disc.banner != null and ft.banner.visible and disc.banner.visible

## Steps the live banner tweens with a fixed delta until the queue is empty. Returns
## {"entries": [[top, label], ...], "durations": [seconds, ...], "both": bool}.
func _drain(ft: FastTravel, disc: Discoveries, dt := DT, max_time := 80.0) -> Dictionary:
	var entries: Array = []
	var durations: Array = []
	var both := false
	var cur: Node = null
	var cur_tw: Tween = null
	var cur_t := 0.0
	var cur_top := ""
	var cur_label := ""
	var t := 0.0
	while t < max_time:
		if _both_visible(ft, disc):
			both = true
		if cur != null and not cur_tw.is_valid():
			entries.append([cur_top, cur_label])
			durations.append(cur_t)
			cur = null
			cur_tw = null
			cur_t = 0.0
		var tw := _tween_of(ft, disc)
		if tw == null:
			break
		if tw != cur_tw:
			cur_tw = tw
			cur = _owner_of(ft, disc, tw)
			cur_t = 0.0
			cur_top = str(cur.get("banner_top").text)
			cur_label = str(cur.get("banner_label").text)
		tw.custom_step(dt)
		cur_t += dt
		t += dt
		if _both_visible(ft, disc):
			both = true
	return {"entries": entries, "durations": durations, "both": both}

func _labels(res: Dictionary) -> Array:
	var out: Array = []
	for e in res.entries:
		out.append(e[1])
	return out

func _top_labels(res: Dictionary) -> Array:
	var out: Array = []
	for e in res.entries:
		out.append(e[0])
	return out

func _close(a: float, b: float, tol := 0.08) -> bool:
	return absf(a - b) <= tol

func _clear(ft: FastTravel, disc: Discoveries) -> void:
	ft._banner_queue().cancel_all()
	if ft._banner_tween is Tween and (ft._banner_tween as Tween).is_valid():
		(ft._banner_tween as Tween).kill()
	if disc._banner_tween is Tween and (disc._banner_tween as Tween).is_valid():
		(disc._banner_tween as Tween).kill()

func _run() -> void:
	root.size = Vector2i(1280, 720)
	_rm(TEST_TRAVEL_CFG)
	_rm(TEST_POI_CFG)
	FastTravel.default_cfg_path = TEST_TRAVEL_CFG
	Discoveries.default_cfg_path = TEST_POI_CFG
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	await _frames(8)
	var data := main.get_node_or_null("MapData") as MapData
	var disc := main.get_node_or_null("Discoveries") as Discoveries
	var player := main.get_node_or_null("Player") as CharacterBody3D
	check(data != null and disc != null and player != null, "world, map data, discoveries and player are present")
	if data == null or disc == null or player == null:
		quit(1)
		return
	var ft: FastTravel = data.travel
	check(ft != null, "FastTravel is present")
	if ft == null:
		quit(1)
		return
	ft.set_process(false)
	disc.set_process(false)
	_clear(ft, disc)
	var queue := ft._banner_queue()
	check(queue != null and queue == disc._banner_queue(), "FastTravel and Discoveries share one BannerQueue")
	var poi_a := _poi("banner_a", "The Quiet Hermitage", "sect")
	var poi_b := _poi("banner_b", "Rillmint Spring", "spring")
	var poi_c := _poi("banner_c", "Mist Cave", "cave")

	# --- AC-1: both requested in the same frame, FastTravel first
	_clear(ft, disc)
	ft._show_banner("The Mistsea")
	disc._show_banner(poi_a)
	check(ft.banner.visible and ft.banner_label.text == "The Mistsea" and ft.banner_top.text == "ENTERING",
		"AC-1 same frame (travel first): the ENTERING banner shows first")
	check(not disc.banner.visible, "AC-1 same frame (travel first): the DISCOVERED banner waits")
	var r: Dictionary = _drain(ft, disc)
	check(not r.both, "AC-1 same frame (travel first): the two banners are never visible together")
	check(_labels(r) == ["The Mistsea", poi_a.name], "AC-1 same frame (travel first): both show in order (%s)" % str(_labels(r)))
	check(_top_labels(r) == ["ENTERING", "DISCOVERED  ·  SECT SITE"], "AC-1 same frame (travel first): each banner keeps its own header (%s)" % str(_top_labels(r)))
	check(r.durations.size() == 2 and _close(r.durations[0], TRAVEL_DURATION) and _close(r.durations[1], DISCOVERY_DURATION),
		"AC-1 same frame (travel first): each banner gets its full duration (%s)" % str(r.durations))

	# --- AC-1: both requested in the same frame, Discoveries first
	_clear(ft, disc)
	disc._show_banner(poi_b)
	ft._show_banner("The Kettle Hills")
	check(disc.banner.visible and disc.banner_label.text == poi_b.name and disc.banner_top.text == "DISCOVERED  ·  SPIRIT SPRING",
		"AC-1 same frame (discovery first): the DISCOVERED banner shows first")
	check(not ft.banner.visible, "AC-1 same frame (discovery first): the ENTERING banner waits")
	r = _drain(ft, disc)
	check(not r.both, "AC-1 same frame (discovery first): never both visible")
	check(_labels(r) == [poi_b.name, "The Kettle Hills"], "AC-1 same frame (discovery first): both show in order (%s)" % str(_labels(r)))
	check(r.durations.size() == 2 and _close(r.durations[0], DISCOVERY_DURATION) and _close(r.durations[1], TRAVEL_DURATION),
		"AC-1 same frame (discovery first): each banner gets its full duration (%s)" % str(r.durations))

	# --- AC-1: second request arrives while the first is already showing (both orders)
	_clear(ft, disc)
	ft._show_banner("The Mistsea")
	_drain_for(ft, disc, 1.0)
	disc._show_banner(poi_c)
	check(ft.banner.visible and not disc.banner.visible, "AC-1 travel showing then discovery requested: first keeps the screen")
	r = _drain(ft, disc)
	check(not r.both, "AC-1 travel showing then discovery requested: never both visible")
	check(_labels(r) == ["The Mistsea", poi_c.name], "AC-1 travel showing then discovery requested: the queued one shows afterwards (%s)" % str(_labels(r)))
	check(r.durations.size() == 2 and _close(r.durations[1], DISCOVERY_DURATION),
		"AC-1 travel showing then discovery requested: queued banner gets its full duration (%s)" % str(r.durations))

	_clear(ft, disc)
	disc._show_banner(poi_a)
	_drain_for(ft, disc, 1.0)
	ft._show_banner("The Kettle Hills")
	check(disc.banner.visible and not ft.banner.visible, "AC-1 discovery showing then travel requested: first keeps the screen")
	r = _drain(ft, disc)
	check(not r.both, "AC-1 discovery showing then travel requested: never both visible")
	check(_labels(r) == [poi_a.name, "The Kettle Hills"], "AC-1 discovery showing then travel requested: the queued one shows afterwards (%s)" % str(_labels(r)))
	check(r.durations.size() == 2 and _close(r.durations[1], TRAVEL_DURATION),
		"AC-1 discovery showing then travel requested: queued banner gets its full duration (%s)" % str(r.durations))

	# --- AC-2: three discoveries in a row all show in order, none lost
	_clear(ft, disc)
	disc._show_banner(_poi("d1", "First Hollow", "cave"))
	disc._show_banner(_poi("d2", "Second Hollow", "spring"))
	disc._show_banner(_poi("d3", "Third Hollow", "sect"))
	check(queue.pending_count() == 2, "AC-2 three requests queue two behind the one showing (%d)" % queue.pending_count())
	r = _drain(ft, disc)
	check(not r.both, "AC-2 three discoveries: never both visible")
	check(_labels(r) == ["First Hollow", "Second Hollow", "Third Hollow"], "AC-2 three discoveries show in order, none lost (%s)" % str(_labels(r)))
	var all_full: bool = r.durations.size() == 3
	for d in r.durations:
		if not _close(float(d), DISCOVERY_DURATION):
			all_full = false
	check(all_full, "AC-2 each of the three gets its full duration (%s)" % str(r.durations))

	# mix of both owners in one burst keeps arrival order
	_clear(ft, disc)
	disc._show_banner(_poi("m1", "Mistfall Spring", "spring"))
	ft._show_banner("The Reed Flats")
	disc._show_banner(_poi("m2", "Reed Hermitage", "sect"))
	ft._show_banner("The Grey Steps")
	r = _drain(ft, disc)
	check(not r.both, "AC-2 mixed burst: never both visible")
	check(_labels(r) == ["Mistfall Spring", "The Reed Flats", "Reed Hermitage", "The Grey Steps"],
		"AC-2 mixed burst keeps first-come order across both owners (%s)" % str(_labels(r)))

	# cap: pending queue stops at BannerQueue.MAX_PENDING, documented
	_clear(ft, disc)
	disc._show_banner(_poi("cap0", "Cap 0", "spring"))
	var total := 1 + BannerQueue.MAX_PENDING + 3
	for i in range(1, total):
		disc._show_banner(_poi("cap%d" % i, "Cap %d" % i, "spring"))
	check(queue.pending_count() == BannerQueue.MAX_PENDING and BannerQueue.MAX_PENDING <= 16,
		"AC-2 pending requests are capped at %d (pending %d)" % [BannerQueue.MAX_PENDING, queue.pending_count()])
	r = _drain(ft, disc)
	check(not r.both and r.entries.size() == 1 + BannerQueue.MAX_PENDING,
		"AC-2 the showing plus %d queued banners all play, the overflow is dropped (%d shown)" % [BannerQueue.MAX_PENDING, r.entries.size()])
	check(_labels(r)[0] == "Cap 0" and _labels(r)[-1] == "Cap %d" % BannerQueue.MAX_PENDING,
		"AC-2 capped queue keeps FIFO order (first %s, last %s)" % [str(_labels(r)[0]), str(_labels(r)[-1])])

	# --- AC-3a: save load (apply_state) while a banner shows and another waits
	_clear(ft, disc)
	ft._show_banner("Before load")
	disc._show_banner(poi_a)
	check(ft.banner.visible and queue.is_showing() and queue.pending_count() == 1, "AC-3 setup: one banner showing, one queued")
	ft.apply_state(ft.to_state())
	disc.apply_state(disc.to_state())
	check(not ft.banner.visible and not disc.banner.visible and not queue.is_showing() and queue.pending_count() == 0,
		"AC-3 apply_state (save load) clears the showing and queued banners without leaving a stuck queue")
	check(_tween_of(ft, disc) == null, "AC-3 no banner tween is left running after apply_state")
	disc._show_banner(poi_b)
	check(disc.banner.visible and disc.banner_label.text == poi_b.name, "AC-3 the next request after a save load still shows")
	r = _drain(ft, disc)
	check(not r.both and _labels(r) == [poi_b.name] and _close(r.durations[0], DISCOVERY_DURATION),
		"AC-3 banner after the load plays its full duration (%s)" % str(r.durations))

	# --- AC-3b: a travel skip while banners are showing/queued
	_clear(ft, disc)
	var array_id := str(ft.arrays[0].id)
	ft.attuned[array_id] = true
	Game.vitals().reset()
	var started := ft.travel_to(array_id)
	if started:
		check(ft.flight != null and ft.flight.is_flying(), "AC-3 travel started for the skip check")
		ft._show_banner("Skipped trip")
		disc._show_banner(poi_c)
		check(ft.banner.visible and queue.pending_count() == 1, "AC-3 travel: banner showing and second queued during flight")
		ft.flight.skip()
		check(not ft.is_travelling() and not ft.flight.is_flying(), "AC-3 travel skip finished the flight")
		check(queue.is_showing() and queue.pending_count() == 1, "AC-3 travel skip leaves the banner queue intact")
		r = _drain(ft, disc)
		check(not r.both and _labels(r) == ["Skipped trip", poi_c.name],
			"AC-3 travel skip: showing and queued banners both finish in order (%s)" % str(_labels(r)))
		ft._show_banner("After skip")
		check(ft.banner.visible and ft.banner_label.text == "After skip", "AC-3 the next request after a travel skip still shows")
		r = _drain(ft, disc)
		check(not r.both and _labels(r) == ["After skip"], "AC-3 banner after skip plays to the end (%s)" % str(_labels(r)))
	else:
		check(false, "AC-3 travel could not start for the skip check")

	# --- AC-5: no per-frame work while idle
	_clear(ft, disc)
	var untyped_q: Variant = queue
	check(untyped_q is BannerQueue and not (untyped_q is Node), "AC-5 the queue is a plain RefCounted, not a processing node")
	check(not queue.has_method("_process") and not queue.has_method("_physics_process"), "AC-5 the queue has no per-frame callbacks")
	check(not queue.is_showing() and queue.pending_count() == 0, "AC-5 idle queue is empty")
	check(_tween_of(ft, disc) == null, "AC-5 no tween is left running while idle")
	ft._show_banner("Idle check")
	r = _drain(ft, disc)
	check(not r.both and _labels(r) == ["Idle check"] and not queue.is_showing() and _tween_of(ft, disc) == null,
		"AC-5 after playing, the queue returns to idle with no tween left")

	_rm(TEST_TRAVEL_CFG)
	_rm(TEST_POI_CFG)
	check(not FileAccess.file_exists(TEST_TRAVEL_CFG) and not FileAccess.file_exists(TEST_POI_CFG), "the test cfg files are deleted")
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

## Advances the current banner (and anything that follows) by `seconds` with the fixed delta.
func _drain_for(ft: FastTravel, disc: Discoveries, seconds: float) -> void:
	var t := 0.0
	while t < seconds - 0.000001:
		var d := minf(DT, seconds - t)
		var tw := _tween_of(ft, disc)
		if tw == null:
			return
		tw.custom_step(d)
		t += d
