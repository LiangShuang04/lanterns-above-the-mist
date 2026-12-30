class_name EnemyProfiler
extends RefCounted
## Opt-in instrumentation; no wall-clock calls in normal play.
static var enabled := OS.get_environment("ENEMY_PROFILE") == "1"
static var totals := {}
static var counts := {}

static func add(section: String, started: int) -> void:
	if enabled:
		totals[section] = int(totals.get(section, 0)) + Time.get_ticks_usec() - started
		counts[section] = int(counts.get(section, 0)) + 1

static func reset() -> void:
	totals.clear()
	counts.clear()

static func report(ticks: int) -> void:
	for section in totals:
		print("ENEMY PROFILE %s: %.4f ms/tick, %.2f calls/tick" % [section, float(totals[section]) / maxf(ticks, 1) / 1000, float(counts[section]) / maxf(ticks, 1)])
