extends Node
## Удерживает интерактивные Control внутри безопасной области Android, не сужая фон.
## DisplayServer сообщает safe area в экранных пикселях, поэтому пересчёт выполняется
## через screen transform конкретного Control и работает при любом canvas stretch.

const LEFT := 1
const TOP := 2
const RIGHT := 4
const BOTTOM := 8
const ALL := LEFT | TOP | RIGHT | BOTTOM

var _tracked: Array[Dictionary] = []
var _last_window_rect := Rect2i()
var _last_safe_rect := Rect2i()

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_refresh_state()

func _process(_delta: float) -> void:
	var window_rect := _window_rect()
	var safe_rect := _safe_rect(window_rect)
	if window_rect == _last_window_rect and safe_rect == _last_safe_rect:
		return
	_last_window_rect = window_rect
	_last_safe_rect = safe_rect
	_apply_all.call_deferred()

## Регистрирует сценовый Control. Если он уже находится дальше от края, его положение
## не меняется; сдвиг добавляется только при фактическом пересечении unsafe area.
func track(control: Control, edges: int, padding: float = 0.0) -> void:
	if control == null:
		return
	for entry in _tracked:
		var existing := (entry["ref"] as WeakRef).get_ref() as Control
		if existing == control:
			return
	_tracked.append({
		"ref": weakref(control),
		"edges": edges,
		"padding": padding,
		"base": Vector4(
			control.offset_left,
			control.offset_top,
			control.offset_right,
			control.offset_bottom
		),
	})
	_apply_control.call_deferred(_tracked.back())

func _refresh_state() -> void:
	_last_window_rect = _window_rect()
	_last_safe_rect = _safe_rect(_last_window_rect)

func _apply_all() -> void:
	var alive: Array[Dictionary] = []
	for entry in _tracked:
		var control := (entry["ref"] as WeakRef).get_ref() as Control
		if control == null:
			continue
		alive.append(entry)
		_apply_control(entry)
	_tracked = alive

func _apply_control(entry: Dictionary) -> void:
	var control := (entry["ref"] as WeakRef).get_ref() as Control
	if control == null or not control.is_inside_tree():
		return
	var base: Vector4 = entry["base"]
	control.offset_left = base.x
	control.offset_top = base.y
	control.offset_right = base.z
	control.offset_bottom = base.w
	control.force_update_transform()
	if OS.get_name() != "Android":
		return

	var safe := Rect2(_safe_rect(_window_rect()))
	if safe.size.x <= 0.0 or safe.size.y <= 0.0:
		return
	var screen_transform := control.get_screen_transform()
	var screen_rect := screen_transform * Rect2(Vector2.ZERO, control.size)
	var scale_x := maxf(screen_transform.x.length(), 0.001)
	var scale_y := maxf(screen_transform.y.length(), 0.001)
	var padding := float(entry["padding"])
	var padded_safe := safe.grow_individual(
		-padding * scale_x,
		-padding * scale_y,
		-padding * scale_x,
		-padding * scale_y
	)
	var left_overlap := maxf(padded_safe.position.x - screen_rect.position.x, 0.0) / scale_x
	var top_overlap := maxf(padded_safe.position.y - screen_rect.position.y, 0.0) / scale_y
	var right_overlap := maxf(screen_rect.end.x - padded_safe.end.x, 0.0) / scale_x
	var bottom_overlap := maxf(screen_rect.end.y - padded_safe.end.y, 0.0) / scale_y
	var edges := int(entry["edges"])

	if edges & LEFT and edges & RIGHT:
		control.offset_left = base.x + left_overlap
		control.offset_right = base.z - right_overlap
	elif edges & LEFT:
		control.offset_left = base.x + left_overlap
		control.offset_right = base.z + left_overlap
	elif edges & RIGHT:
		control.offset_left = base.x - right_overlap
		control.offset_right = base.z - right_overlap

	if edges & TOP and edges & BOTTOM:
		control.offset_top = base.y + top_overlap
		control.offset_bottom = base.w - bottom_overlap
	elif edges & TOP:
		control.offset_top = base.y + top_overlap
		control.offset_bottom = base.w + top_overlap
	elif edges & BOTTOM:
		control.offset_top = base.y - bottom_overlap
		control.offset_bottom = base.w - bottom_overlap

func _window_rect() -> Rect2i:
	return Rect2i(DisplayServer.window_get_position(), DisplayServer.window_get_size())

func _safe_rect(window_rect: Rect2i) -> Rect2i:
	if OS.get_name() != "Android":
		return window_rect
	var display_safe := DisplayServer.get_display_safe_area()
	var clipped := display_safe.intersection(window_rect)
	return clipped if clipped.size.x > 0 and clipped.size.y > 0 else window_rect
