class_name BannerQueue
extends RefCounted
## Shared FIFO for the map's calligraphy banners (FastTravel "ENTERING" and Discoveries
## "DISCOVERED"). Only one banner is visible at a time: a second request waits until the
## first one has finished its full fade-in / hold / fade-out, then shows its own text.
## Up to MAX_PENDING requests wait behind the showing banner; requests beyond that cap are
## dropped (nothing already queued is lost). The queue is signal-driven (owner tween
## `finished` and banner `visibility_changed`), so it does no per-frame work while idle.
##
## Owners expose `banner: Control`, `_banner_tween: Tween` and
## `_present_banner(top: String, main: String) -> Tween`.

const MAX_PENDING := 16

var _pending: Array[Dictionary] = []
var _current: Dictionary = {}
var _showing := false
var _advancing := false
var _watched: Dictionary = {}

## Asks to show a banner owned by `owner`. Starts at once when no banner is up, else queues.
func request(owner: Node, top: String, main: String) -> void:
	if not _owner_ok(owner):
		return
	_watch(owner)
	if owner.has_method("_prepare_banner") and not (_showing and _current.get("owner") == owner):
		owner.call("_prepare_banner", top, main)
	_prune_pending()
	if _showing and not _current_ok():
		_drop_current()
		_advance()
	var req := {"owner": owner, "top": top, "main": main}
	if _showing:
		if _pending.size() < MAX_PENDING:
			_pending.append(req)
		return
	_current = req
	_showing = true
	_present(req)

## Drops the showing banner and every queued request (save load / new game / reload).
func cancel_all() -> void:
	_advancing = true
	if _showing and not _current.is_empty():
		_hide_owner(_current.get("owner"))
	_advancing = false
	_current = {}
	_showing = false
	_pending.clear()

func pending_count() -> int:
	return _pending.size()

func is_showing() -> bool:
	return _showing

func _owner_ok(owner: Variant) -> bool:
	if not (owner is Node) or not is_instance_valid(owner):
		return false
	return (owner as Node).get("banner") is Control

func _current_ok() -> bool:
	if not _showing or _current.is_empty():
		return false
	var owner: Node = _current.get("owner")
	if not _owner_ok(owner):
		return false
	var b := owner.get("banner") as Control
	if not b.visible:
		return false
	var tw = owner.get("_banner_tween")
	if tw is Tween and not (tw as Tween).is_valid():
		return false
	return true

func _prune_pending() -> void:
	for i in range(_pending.size() - 1, -1, -1):
		if not _owner_ok(_pending[i].get("owner")):
			_pending.remove_at(i)

func _watch(owner: Node) -> void:
	var id := owner.get_instance_id()
	if _watched.has(id):
		return
	var b := owner.get("banner") as Control
	if b == null:
		return
	_watched[id] = owner
	if not b.visibility_changed.is_connected(_on_banner_visibility_changed.bind(owner)):
		b.visibility_changed.connect(_on_banner_visibility_changed.bind(owner))

func _present(req: Dictionary) -> void:
	var owner: Node = req.get("owner")
	if not _owner_ok(owner):
		_complete(owner, false)
		return
	var top := str(req.get("top", ""))
	var main_text := str(req.get("main", ""))
	var tw = owner.call("_present_banner", top, main_text)
	var b := owner.get("banner") as Control
	if b == null or not b.visible:
		_complete(owner, false)
		return
	if tw is Tween and (tw as Tween).is_valid():
		(tw as Tween).finished.connect(_on_tween_finished.bind(owner), CONNECT_ONE_SHOT)

func _on_tween_finished(owner: Node) -> void:
	_complete(owner, true)

func _on_banner_visibility_changed(owner: Node) -> void:
	if _advancing or not _showing or _current.is_empty():
		return
	if _current.get("owner") != owner:
		return
	var b := owner.get("banner") as Control
	if b != null and b.visible:
		return
	# Hidden from outside (test, load, owner reset): finish it and move on.
	_complete(owner, true)

func _complete(owner: Node, hide_now: bool) -> void:
	if _advancing or not _showing or _current.is_empty():
		return
	if _current.get("owner") != owner:
		return
	_advancing = true
	if hide_now:
		_hide_owner(owner)
	_current = {}
	_showing = false
	_advancing = false
	_advance()

func _drop_current() -> void:
	_advancing = true
	if not _current.is_empty():
		_hide_owner(_current.get("owner"))
	_current = {}
	_showing = false
	_advancing = false

func _advance() -> void:
	if _showing:
		return
	while not _pending.is_empty():
		var req: Dictionary = _pending.pop_front()
		if not _owner_ok(req.get("owner")):
			continue
		_current = req
		_showing = true
		_present(req)
		return

func _hide_owner(owner: Variant) -> void:
	if not is_instance_valid(owner) or not (owner is Node):
		return
	var node := owner as Node
	var tw = node.get("_banner_tween")
	if tw is Tween and (tw as Tween).is_valid():
		(tw as Tween).kill()
	var b = node.get("banner")
	if b is Control:
		(b as Control).modulate.a = 0.0
		(b as Control).visible = false
