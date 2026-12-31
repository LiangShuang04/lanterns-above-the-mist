extends SceneTree
## Map polish tests: godot --headless --path . --script res://tests/test_map_polish.gd
## Covers the unfold animation, smooth cursor zoom + drag inertia, hover tooltips, loot
## clustering, label readability (title / legend / icons, collapsible legend) and waypoints.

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
		push_error("map polish test suite timed out")
		quit(1))

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _wait(s: float) -> void:
	await create_timer(s, true).timeout

func _key(code: Key) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = true
	Input.parse_input_event(e)
	var up := e.duplicate() as InputEventKey
	up.pressed = false
	Input.parse_input_event(up)

func _run() -> void:
	root.size = Vector2i(1280, 720)
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await _frames(6)
	var full := main.get_node_or_null("WorldMap") as WorldMap
	var data := main.get_node_or_null("MapData") as MapData
	var player := main.get_node("Player") as CharacterBody3D
	check(full != null and data != null, "full map and map data are in the world")
	if full == null or data == null:
		quit(1)
		return
	var me_xz := func() -> Vector2: return Vector2(player.global_position.x, player.global_position.z)

	# --- 1. open/close animation: unfolds with scale+fade, tween runs while paused
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_key(KEY_M)
	await _frames(1)
	check(full.is_open and full.visible and paused, "M opens the map and pauses the tree")
	check(full.root.modulate.a < 0.9 and full.sheet.scale.x < 1.0, "the unfold starts faded and scaled (a=%.2f s=%.2f)" % [full.root.modulate.a, full.sheet.scale.x])
	var a0: float = full.root.modulate.a
	var s0: float = full.sheet.scale.x
	await _wait(0.08)
	check(full.root.modulate.a > a0 and full.sheet.scale.x > s0, "the tween keeps running while the tree is paused (a %.2f→%.2f, s %.2f→%.2f)" % [a0, full.root.modulate.a, s0, full.sheet.scale.x])
	await _wait(0.4)
	check(absf(full.root.modulate.a - 1.0) < 0.01 and full.sheet.scale.distance_to(Vector2.ONE) < 0.01, "the unfold finishes crisp and full size")

	# M during the opening closes it cleanly
	_key(KEY_M)
	await _wait(0.4)
	_key(KEY_M)
	await _frames(1)
	check(full.is_open and full.visible and paused, "reopened")
	_key(KEY_M)
	await _frames(1)
	check(not full.is_open and not paused, "M mid-unfold closes at once and unpauses")
	await _wait(0.35)
	check(not full.visible, "hidden when the closing tween ends")
	# reopen then Esc mid-unfold
	_key(KEY_M)
	await _frames(1)
	_key(KEY_ESCAPE)
	await _frames(1)
	check(not full.is_open and not paused, "Esc mid-unfold closes at once")
	await _wait(0.35)
	# M mid-close reopens
	_key(KEY_M)
	await _frames(1)
	_key(KEY_M)
	await _frames(1)
	_key(KEY_M)
	await _frames(1)
	check(full.is_open and full.visible and paused, "M mid-close reopens")
	await _wait(0.4)

	# --- 1b. a map rolling shut no longer blocks pause or map toggle
	_key(KEY_M)
	await _frames(1)
	check(full.visible and not full.is_open, "the scroll is still rolling shut during the close tween")
	check(not UiScreen.any_open(self, null), "a closing map is not a blocking ui_screen")
	_key(KEY_P)
	await _frames(1)
	var pmenu := main.get_node_or_null("PauseMenu") as CanvasLayer
	check(pmenu != null and pmenu.visible and paused, "P pauses right after the map closes (within the close tween)")
	if pmenu != null and pmenu.visible and pmenu.has_method("resume"):
		pmenu.call("resume")
	await _frames(1)
	_key(KEY_M)
	await _frames(1)
	check(full.is_open and full.visible and paused, "M reopens the map during the close tween")
	await _wait(0.4)

	# --- 2. smooth zoom toward the cursor, eased (not stepped)
	full.set_zoom(WorldMap.MIN_ZOOM)
	await _frames(1)
	var q := full.sheet.size * Vector2(0.5, 0.5 + 0.2)
	var pin0 := full.sheet_to_world(q)
	var wu := InputEventMouseButton.new()
	wu.button_index = MOUSE_BUTTON_WHEEL_UP
	wu.pressed = true
	wu.position = q
	full._on_gui_input(wu)
	check(full.zoom > 1.05, "the wheel raises the target zoom (%.3f)" % full.zoom)
	check(absf(full.view_zoom() - 1.0) < 0.001, "the drawn zoom eases instead of jumping (view %.3f)" % full.view_zoom())
	await _wait(0.06)
	check(full.view_zoom() > 1.005 and full.view_zoom() < full.zoom, "mid-ease the drawn zoom is between start and target (%.3f of %.3f)" % [full.view_zoom(), full.zoom])
	await _wait(0.7)
	check(absf(full.view_zoom() - full.zoom) < 0.002, "the drawn zoom reaches the target (%.3f)" % full.view_zoom())
	check(full.sheet_to_world(q).distance_to(pin0) < 0.08, "the point under the cursor stays put while zooming (%.2f m off)" % full.sheet_to_world(q).distance_to(pin0))

	# drag pan with inertia, clamped to the sheet
	full.set_zoom(3.0)
	full.center = Vector2.ZERO
	full._clamp_center()
	full._apply_view()
	var c := full.sheet.size * 0.5
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = c
	full._on_gui_input(press)
	await _wait(0.03)
	var mv := InputEventMouseMotion.new()
	mv.relative = Vector2(10, 0)
	mv.position = c + Vector2(10, 0)
	full._on_gui_input(mv)
	var rel := InputEventMouseButton.new()
	rel.button_index = MOUSE_BUTTON_LEFT
	rel.pressed = false
	rel.position = c + Vector2(10, 0)
	full._on_gui_input(rel)
	var cx0 := full.center.x
	check(cx0 < -0.1, "dragging pans the map (center.x %.2f)" % cx0)
	await _wait(0.08)
	check(full.center.x < cx0 - 0.02, "the pan carries on with inertia after release (%.2f → %.2f)" % [cx0, full.center.x])
	await _wait(1.2)
	var cx1 := full.center.x
	await _wait(0.15)
	check(absf(full.center.x - cx1) < 0.005, "the inertia dies out (%.3f)" % full.center.x)
	check(absf(full.center.x) <= MapData.HALF + 6.0 and absf(full.center.y) <= MapData.HALF + 6.0, "inertia stays clamped on the sheet")
	# a long fling stops at the sheet edge, never past it
	full.set_zoom(2.0)
	for i in 30:
		var p2 := InputEventMouseButton.new()
		p2.button_index = MOUSE_BUTTON_LEFT
		p2.pressed = true
		p2.position = c
		full._on_gui_input(p2)
		var m2 := InputEventMouseMotion.new()
		m2.relative = Vector2(120, 0)
		m2.position = c + Vector2(120, 0)
		full._drag = true
		full._drag_t = Time.get_ticks_usec() - 16000
		full._on_gui_input(m2)
		var r2 := InputEventMouseButton.new()
		r2.button_index = MOUSE_BUTTON_LEFT
		r2.pressed = false
		r2.position = c + Vector2(120, 0)
		full._on_gui_input(r2)
	await _wait(1.5)
	check(absf(full.center.x) <= MapData.HALF + 6.0 and absf(full.center.y) <= MapData.HALF + 6.0, "even a hard fling stays on the sheet (%.2f, %.2f)" % [full.center.x, full.center.y])
	full.set_zoom(1.6)
	full.center = me_xz.call()
	full._clamp_center()
	full._apply_view()
	await _frames(2)

	# --- 3. hover tooltip: name, type, distance
	var at3 := player.global_position + Vector3(8, 0, -6)
	var pin := data.add_marker("quest", at3, "Test Lookout")
	data.refresh()
	await _frames(1)
	var s3 := full.world_to_sheet(pin.pos)
	full._set_pointer_sheet(s3)
	await _wait(0.06)
	var ht := full.hovered_text()
	var d3 := roundi(me_xz.call().distance_to(pin.pos))
	check(ht.contains("Test Lookout") and ht.contains(data.types["quest"].label), "hovering a marker names it and its type (%s)" % ht)
	check(ht.contains("%d m" % d3), "the tooltip shows the distance from the player (%d m)" % d3)
	check(full.tooltip.visible and full.tooltip_label.text == ht, "the tooltip panel is shown with the hover text")
	check(full.hovered_text() == full._hover_at(s3 + Vector2(4, 3)), "near the icon still hovers it")
	full._set_pointer_sheet(Vector2(-80, -80))
	check(full.hovered_text() == "", "off the markers gives no hover text")
	full._set_pointer_sheet(Vector2.INF)
	data.remove_marker(pin)
	# a site: name, type Site and distance
	var site: MapData.Mark = null
	for m in data.places:
		if m.type == "site":
			site = m
			break
	check(site != null, "a site exists to hover")
	if site != null:
		data.reveal_around(Vector3(site.pos.x, 0, site.pos.y), true)
		data.refresh()
		var s_site := full.world_to_sheet(site.pos)
		await _wait(0.06)
		var hs := full._hover_at(s_site)
		var ds := roundi(me_xz.call().distance_to(site.pos))
		check(hs.contains(site.label) and hs.contains(data.types["site"].label) and hs.contains("%d m" % ds), "hovering a site gives name, type and distance (%s)" % hs)

	# --- 4. loot clustering: stacked pickups share one counted icon
	var item_id := str(Game.items().all_items()[0].id)
	var spawned: Array[Pickup] = []
	var base := player.global_position + Vector3(0, 0, -6)
	for i in 4:
		var pk := Pickup.create(item_id, 1)
		main.add_child(pk)
		pk.global_position = base + Vector3(0.05 * i, 0, 0.05 * (i % 2))
		spawned.append(pk)
	await _frames(2)
	data.refresh()
	await _frames(1)
	full.ink._ensure_placement()
	var biggest := 0
	var sum := 0
	for cnt in full.ink._c_count:
		biggest = maxi(biggest, cnt)
		sum += cnt
	var eligible := 0
	for m in data.loot:
		if m.pos.distance_squared_to(me_xz.call()) < MapData.LOOT_NEAR * MapData.LOOT_NEAR and is_instance_valid(m.node) and m.node.is_inside_tree():
			eligible += 1
	check(biggest >= 4, "4 stacked pickups draw as one cluster (max count %d)" % biggest)
	check(full.cluster_count() >= 1, "cluster_count reports the cluster (%d)" % full.cluster_count())
	check(sum == eligible, "every visible pickup belongs to a cluster (%d of %d)" % [sum, eligible])
	check(full.ink._c_pos.size() < eligible, "clustering draws fewer icons than pickups (%d icons, %d pickups)" % [full.ink._c_pos.size(), eligible])
	# hover a cluster gives a count
	var ci := -1
	for i in full.ink._c_count.size():
		if full.ink._c_count[i] >= 4:
			ci = i
			break
	if ci >= 0:
		var hc := full._hover_at(full.ink._c_pos[ci])
		check(hc.contains("×%d" % full.ink._c_count[ci]) and hc.contains("Loot"), "hovering a cluster shows its count (%s)" % hc)
	for pk in spawned:
		pk.queue_free()
	await _frames(2)
	data.refresh()
	await _frames(1)

	# --- 5. readability: labels clear of title, legend, tab and marker icons
	full.set_zoom(1.6)
	full.center = me_xz.call()
	full._clamp_center()
	full._apply_view()
	await _frames(2)
	var title_r := full.title_rect()
	var legend_r := full.legend_rect()
	check(title_r.size.x > 100.0 and legend_r.size.x > 100.0, "title and legend rects are measured")
	var placed := full.placed_label_rects()
	check(placed.size() > 4, "labels are placed (%d)" % placed.size())
	var hit_title := 0
	var hit_legend := 0
	var hit_icon := 0
	var out_sheet := 0
	for r in placed:
		if r.intersects(title_r):
			hit_title += 1
		if r.intersects(legend_r):
			hit_legend += 1
		if r.position.x < 0.0 or r.position.y < 0.0 or r.end.x > full.sheet.size.x or r.end.y > full.sheet.size.y:
			out_sheet += 1
		for ic in full.ink._icons:
			if r.intersects(ic):
				hit_icon += 1
				break
	check(hit_title == 0, "no label overlaps the title (%d)" % hit_title)
	check(hit_legend == 0, "no label overlaps the legend (%d)" % hit_legend)
	check(hit_icon == 0, "no label sits on a marker icon (%d)" % hit_icon)
	check(out_sheet == 0, "no label is clipped by the sheet edge (%d)" % out_sheet)
	# region names and notes stay clear of the legend too (zoomed out)
	full.set_zoom(1.0)
	await _frames(2)
	var placed1 := full.placed_label_rects()
	var hit_legend1 := 0
	for r in placed1:
		if r.intersects(full.legend_rect()):
			hit_legend1 += 1
	check(hit_legend1 == 0, "at 1× the legend covers no label (%d)" % hit_legend1)
	# L collapses the legend, freeing its space; labels avoid the small tab
	_key(KEY_L)
	await _frames(3)
	check(full._legend_collapsed and not full.legend.visible and full.legend_tab.visible, "L collapses the legend to a small tab")
	var tab_r := full.legend_tab_rect()
	var hit_tab := 0
	for r in full.placed_label_rects():
		if r.intersects(tab_r):
			hit_tab += 1
	check(tab_r.size.x > 0.0 and hit_tab == 0, "labels avoid the collapsed legend tab (%d)" % hit_tab)
	_key(KEY_L)
	await _frames(3)
	check(not full._legend_collapsed and full.legend.visible and not full.legend_tab.visible, "L again expands the legend")

	# --- 6. waypoint: snap to a nearby marker/site and name it; dashed line + distance
	full.set_zoom(1.6)
	full.center = me_xz.call()
	full._clamp_center()
	full._apply_view()
	data.clear_waypoint()
	data.reveal_around(Vector3(site.pos.x, 0, site.pos.y), true)
	data.refresh()
	await _frames(2)
	ink_ensure(full)
	var sp := full.world_to_sheet(site.pos)
	full.set_waypoint_at_screen(sp + Vector2(6, 5))
	check(data.waypoint != null, "right-click near a site sets a waypoint")
	if data.waypoint:
		check(data.waypoint.pos.distance_to(site.pos) < 0.01, "it snaps to the site (%.2f m off)" % data.waypoint.pos.distance_to(site.pos))
		check(data.waypoint.label == site.label, "and is named after the site (%s)" % data.waypoint.label)
	await _frames(2)
	check(full.ink._wp_on, "a dashed line is laid out from the player to the waypoint")
	var want_d := "%d m" % roundi(me_xz.call().distance_to(site.pos))
	check(full.ink._wp_dist == want_d, "the line carries the distance (%s)" % full.ink._wp_dist)
	# hovering the waypoint names it too
	var hw := full._hover_at(full.world_to_sheet(site.pos))
	check(hw.contains(site.label) and hw.contains(data.types["waypoint"].label), "hovering the waypoint tooltip names it (%s)" % hw)
	# right-clicking the waypoint clears it
	full.set_waypoint_at_screen(sp + Vector2(2, 1))
	check(data.waypoint == null, "right-clicking the waypoint clears it")
	# right-click through the input handler snaps to a marker
	var rc := InputEventMouseButton.new()
	rc.button_index = MOUSE_BUTTON_RIGHT
	rc.pressed = true
	rc.position = sp + Vector2(-5, -4)
	full._on_gui_input(rc)
	check(data.waypoint != null and data.waypoint.label == site.label, "a right-click event on a site snaps and names the waypoint")
	data.clear_waypoint()
	# empty ground: a plain named waypoint at the clicked spot
	full.set_zoom(1.0)
	full.center = Vector2.ZERO
	full._clamp_center()
	full._apply_view()
	await _frames(2)
	var empty_scr := Vector2.INF
	for w in [Vector2(52, 52), Vector2(-52, 52), Vector2(52, -52), Vector2(-52, -52), Vector2(0, 56), Vector2(0, -56)]:
		var scr := full.world_to_sheet(w)
		ink_ensure(full)
		if Rect2(Vector2.ZERO, full.sheet.size).has_point(scr) and full.ink.nearest_marker(scr, WorldMap.SNAP_PX) < 0:
			empty_scr = scr
			break
	check(empty_scr != Vector2.INF, "found an empty spot on the sheet")
	if empty_scr != Vector2.INF:
		var want_w := full.sheet_to_world(empty_scr)
		full.set_waypoint_at_screen(empty_scr)
		check(data.waypoint != null and data.waypoint.pos.distance_to(want_w) < 0.01, "empty ground drops the waypoint at the click")
		check(data.waypoint != null and data.waypoint.label == "Waypoint", "an unsnapped waypoint is called Waypoint")
		full.set_waypoint_at_screen(empty_scr)
		check(data.waypoint == null, "clicking it again clears it")

	# --- performance: the hover path allocates no objects and stays cheap
	data.clear_waypoint()
	full.set_zoom(1.6)
	full.center = me_xz.call()
	full._clamp_center()
	full._apply_view()
	await _frames(2)
	full._set_pointer_sheet(full.sheet.size * 0.4)
	await _frames(2)
	var objs := Performance.get_monitor(Performance.OBJECT_COUNT)
	var t0 := Time.get_ticks_usec()
	for i in 600:
		full._update_hover(full.sheet.size * 0.4, true)
		full._step_motion(0.001)
	var per := (Time.get_ticks_usec() - t0) / 600.0 / 1000.0
	check(Performance.get_monitor(Performance.OBJECT_COUNT) == objs, "hover and motion paths allocate no objects")
	check(per < 0.2, "hover + motion cost < 0.2 ms a frame (%.4f ms)" % per)
	full._set_pointer_sheet(Vector2.INF)

	full.close()
	await _wait(0.3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func ink_ensure(full: WorldMap) -> void:
	full.ink._ensure_placement()
