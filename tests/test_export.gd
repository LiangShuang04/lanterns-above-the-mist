extends SceneTree
## Fast checks of the macOS export preset only (no export is run).
##   godot --headless --path . --script res://tests/test_export.gd

const PRESETS := "res://export_presets.cfg"
const APP_NAME := "Lanterns Above the Mist"
const SMOKE := "res://tools/export_smoke.sh"
const INSTALLER := "res://tools/install_addons.sh"

var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _run() -> void:
	check(str(ProjectSettings.get_setting("application/config/name")) == APP_NAME, "project name is '%s'" % APP_NAME)
	var cfg := ConfigFile.new()
	var err := cfg.load(PRESETS)
	check(err == OK, "export_presets.cfg loads")
	if err != OK:
		quit(1)
		return
	var preset_name := ""
	var preset_section := ""
	var options_section := ""
	for s in cfg.get_sections():
		if s.begins_with("preset.") and not s.ends_with(".options") and str(cfg.get_value(s, "platform", "")) == "macOS":
			preset_name = str(cfg.get_value(s, "name", ""))
			preset_section = s
			options_section = s + ".options"
			break
	check(preset_name == "macOS" and preset_section != "", "preset 'macOS' with platform macOS exists (%s)" % preset_section)
	if preset_section == "":
		quit(1)
		return
	var get := func(key: String, fallback: Variant = null) -> Variant:
		return cfg.get_value(options_section, key, fallback)
	var export_filter := str(cfg.get_value(preset_section, "export_filter", ""))
	var include_filter := str(cfg.get_value(preset_section, "include_filter", ""))
	var exclude_filter := str(cfg.get_value(preset_section, "exclude_filter", ""))
	var export_path := str(cfg.get_value(preset_section, "export_path", ""))
	var runnable := bool(cfg.get_value(preset_section, "runnable", false))

	check(runnable, "preset is runnable")
	check(export_path.begins_with("build/") and export_path.ends_with(".app") and APP_NAME in export_path, "output goes into build/ and is named after the game (%s)" % export_path)
	var arch := str(get.call("binary_format/architecture", ""))
	check(arch in ["arm64", "universal"], "architecture is arm64 or universal (%s)" % arch)
	check(int(get.call("codesign/codesign", 0)) == 1, "ad-hoc signing: codesign/codesign = 1 (built-in ad-hoc), got %s" % str(get.call("codesign/codesign", 0)))
	var bundle_id := str(get.call("application/bundle_identifier", ""))
	check(bundle_id.count(".") >= 2 and not (" " in bundle_id), "bundle identifier is reverse-DNS (%s)" % bundle_id)
	check(str(get.call("application/app_category", "")) == "Games", "app category is Games")
	check(str(get.call("application/short_version", "")) != "" and str(get.call("application/version", "")) != "", "app version strings are set")
	check(bool(get.call("display/high_res", false)), "high-res (Retina) is enabled")
	check(bool(get.call("texture_format/s3tc_bptc", false)) and not bool(get.call("texture_format/etc2_astc", true)), "S3TC/BPTC on, ETC2/ASTC off for macOS")

	check(export_filter == "all_resources", "export_filter is all_resources (%s)" % export_filter)
	var includes_data := "data/*.json" in include_filter or "data/*.json" in export_filter
	check(includes_data and ("data/*.json" in include_filter or "data/*.json" in export_filter), "data/*.json is in the include filter (%s)" % include_filter)
	check("data/enemy_types/bell_warden.json".match("data/*.json"), "data include pattern matches nested data/enemy_types JSON")
	var missing_json := 0
	for f in _files("res://data", "json"):
		missing_json += 1 if not f.match("data/*.json") else 0
	check(missing_json == 0, "data include filter covers all data/*.json files (%d)" % _files("res://data", "json").size())
	for pat in ["tests/*", "tools/*", "graphify-out/*", "docs/*"]:
		check(pat in exclude_filter, "exclude filter contains %s (%s)" % [pat, exclude_filter])

	check(_excluded("addons/zylann.voxel/voxel.gdextension", exclude_filter) and not _excluded("addons/terrain_3d/terrain.gdextension", exclude_filter) and not _excluded("addons/effekseer/effekseer.gdextension", exclude_filter), "unused voxel addon excluded (its bare macOS binary breaks ad-hoc codesign), Terrain3D and Effekseer included")
	var gdexts := _files("res://addons", "gdextension")
	var included: Array[String] = []
	for path in gdexts:
		if not _excluded(path, exclude_filter):
			included.append(path)
	var has_used := included.any(func(p): return p.ends_with("effekseer/effekseer.gdextension")) and included.any(func(p): return p.ends_with("terrain_3d/terrain.gdextension"))
	check(has_used, "Terrain3D and Effekseer GDExtensions are bundled (included: %s)" % str(included))
	var macos_libs_ok := included.size() >= 2
	var lib_report: Array[String] = []
	for path in included:
		var gd := ConfigFile.new()
		if gd.load("res://" + path) != OK:
			macos_libs_ok = false
			lib_report.append("%s: unreadable" % path)
			continue
		var lib_path := ""
		for key in (gd.get_section_keys("libraries") if gd.has_section("libraries") else []):
			var k := str(key)
			if k == "macos.release" or k == "macos":
				lib_path = str(gd.get_value("libraries", key, ""))
		if lib_path == "":
			macos_libs_ok = false
			lib_report.append("%s: no macos library" % path)
		else:
			var resolved := lib_path
			if resolved.begins_with("./"):
				resolved = "res://" + path.get_base_dir() + "/" + resolved.substr(2)
			if not resolved.ends_with(".framework") or not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(resolved)):
				macos_libs_ok = false
				lib_report.append("%s: %s is not a bundled .framework directory" % [path, lib_path])
			elif _excluded(resolved.trim_prefix("res://") + "/*", exclude_filter):
				macos_libs_ok = false
				lib_report.append("%s: excluded %s" % [path, lib_path])
	check(macos_libs_ok, "every bundled GDExtension has a present, unexcluded macOS .framework library (%s)" % (", ".join(lib_report) if lib_report else "%d gdextensions" % included.size()))

	var gitignore := FileAccess.get_file_as_string("res://.gitignore")
	check("build/" in gitignore, ".gitignore ignores build/")

	var installer := FileAccess.get_file_as_string(INSTALLER)
	check(FileAccess.file_exists(INSTALLER) and installer != "", "tools/install_addons.sh exists")
	check("https://github.com/godotengine/godot/releases/download/4.8-stable" in installer and "export_templates.tpz" in installer and "SHA512-SUMS.txt" in installer and "templates/macos.zip" in installer and "shasum -a 512 -c" in installer, "install_addons.sh has the optional macOS template step (download tpz, verify SHA512-SUMS.txt, extract only macos.zip)")
	check("--with-templates" in installer, "install_addons.sh exposes the optional flag --with-templates")

	var smoke := FileAccess.get_file_as_string(SMOKE)
	check(FileAccess.file_exists(SMOKE) and smoke != "", "tools/export_smoke.sh exists")
	check("--headless" in smoke and "--quit-after" in smoke and "SCRIPT ERROR" in smoke, "export_smoke.sh runs headless and windowed with --quit-after and fails on SCRIPT ERROR")
	check("res://scenes/main.tscn" not in smoke and "--smoke-world" in smoke and "SMOKE_WORLD_READY" in smoke and "Aborting" in smoke and "title" in smoke.to_lower(), "export_smoke.sh covers title and main world via --smoke-world + marker, rejects path overrides/Aborting")
	var title_src := FileAccess.get_file_as_string("res://scripts/ui/menus/title_screen.gd")
	check("--smoke-world" in title_src and "SMOKE_WORLD_READY" in title_src and "func _smoke_world" in title_src and "autosave_enabled" in title_src and "start_new_game" in title_src, "title screen has the --smoke-world path: loading screen, world marker, autosave off (no save reset/write)")

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _excluded(path: String, filter: String) -> bool:
	for pat in filter.split(",", false):
		if path.match(pat.strip_edges()):
			return true
	return false

func _files(dir_path: String, ext: String) -> Array[String]:
	var out: Array[String] = []
	var d := DirAccess.open(dir_path)
	if d == null:
		return out
	d.list_dir_begin()
	var name := d.get_next()
	while name != "":
		if name.begins_with("."):
			name = d.get_next()
			continue
		var full := dir_path.path_join(name)
		if d.current_is_dir():
			out.append_array(_files(full, ext))
		elif name.get_extension() == ext:
			out.append(full.trim_prefix("res://"))
		name = d.get_next()
	d.list_dir_end()
	return out
