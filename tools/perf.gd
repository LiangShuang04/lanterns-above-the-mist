extends SceneTree
## Performance pass (run with a window, vsync is switched off):
##   godot --path . --script res://tools/perf.gd -- [label]
## Prints the time to build the world, then for four fixed views the average and worst
## frame time over 240 frames, draw calls, objects and triangles in the frame.

const VIEWS := [["start", 0.0, 20.0], ["ruins", 150.0, 25.0], ["sun", 55.0, 8.0], ["wide", -90.0, 2.0]]

func _init() -> void:
	# "-- label off vsync" measures with vsync on, as people play it (dropped frames show as >12 ms)
	if not "vsync" in OS.get_cmdline_user_args():
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		Engine.max_fps = 0
	var label: String = OS.get_cmdline_user_args()[0] if OS.get_cmdline_user_args().size() > 0 else "run"
	var t0 := Time.get_ticks_usec()
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var build_ms := (Time.get_ticks_usec() - t0) / 1000.0
	await _frames(200)
	var rig = main.get_node("Player/CameraRig")
	# diagnosis: switch parts off, e.g. -- label ssil,ssao,props
	var off: String = OS.get_cmdline_user_args()[1] if OS.get_cmdline_user_args().size() > 1 else ""
	var env: Environment = main.get_node("WorldEnvironment").environment
	for k in off.split(",", false):
		match k:
			"ssil": env.ssil_enabled = false
			"ssao": env.ssao_enabled = false
			"glow": env.glow_enabled = false
			"fog": env.fog_enabled = false
			"shadow": main.get_node("Sun").shadow_enabled = false
			"props": main.get_node("Props").visible = false
			"ruins": main.get_node("Ruins").visible = false
			"dust": main.get_node("Player/Dust").visible = false
			"terrain": main.get_node("Terrain").visible = false
			"occl": root.get_viewport().use_occlusion_culling = false
			"fade":
				for g in main.find_children("*", "GeometryInstance3D", true, false):
					g.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
			"particles":
				for g in main.find_children("*", "GPUParticles3D", true, false):
					g.emitting = false
					g.visible = false
			"ridges":
				for c in main.get_children():
					if c is MeshInstance3D: c.visible = false
	print("%s build %.0f ms" % [label, build_ms])
	for v in VIEWS:
		rig.yaw = deg_to_rad(v[1])
		rig.pitch = deg_to_rad(v[2])
		await _frames(60)
		var worst := 0.0
		var slow := 0
		var t := Time.get_ticks_usec()
		var last := t
		for i in 240:
			await process_frame
			var now := Time.get_ticks_usec()
			worst = maxf(worst, (now - last) / 1000.0)
			if (now - last) / 1000.0 > 12.0:
				slow += 1
			last = now
		var avg := (Time.get_ticks_usec() - t) / 1000.0 / 240.0
		var draws := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
		var objs := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME)
		var tris := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
		print("%-6s %-6s %5.2f ms avg (%4.0f fps)  worst %5.2f ms  >12ms %3d  draws %5d  objects %5d  tris %8d" % [label, v[0], avg, 1000.0 / avg, worst, slow, draws, objs, tris])
	print("%s vram %.0f MB" % [label, RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED) / 1e6])
	quit()

func _frames(n: int) -> void:
	for i in n:
		await process_frame
