extends SceneTree
## Validates every content file in data/ against its schema (scripts/backend/data_validator.gd):
##   godot --headless --path . --script res://tools/validate_data.gd [-- <dir>]
## Prints each error and exits 1 if there are any, 0 when all files are good.

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var dir: String = args[0] if args.size() > 0 else "res://data"
	var errors: Array[String] = preload("res://scripts/backend/data_validator.gd").validate_dir(dir)
	for e in errors:
		printerr("INVALID ", e)
	print("validate_data: %s, %d error(s) in %s" % ["OK" if errors.is_empty() else "FAILED", errors.size(), dir])
	quit(0 if errors.is_empty() else 1)
