extends Control
class_name DriveControls
## Экранный HUD руля (сцена drive_controls.tscn): селектор передач, кнопка типа привода,
## две педали, приборы и верхняя группа поездки. Все элементы — УЗЛЫ СЦЕНЫ, их положение
## правится в редакторе; скрипт лишь подключает поведение к грузовику. Общий для
## drive/refuel/load.
##
## setup(truck, drive_only): drive_only=false прячет верхний маршрутный HUD (на заправке/погрузке нет
## расстояния/карты). drive.gd берёт ссылки speed_readout/distance_readout/pause_menu_button для обновления.

## Имя узла-кнопки передачи в сцене → режим Truck.DriveMode.
const GEAR_NODES := {
	"ParkGearButton": Truck.DriveMode.PARK,
	"ReverseGearButton": Truck.DriveMode.REVERSE,
	"FirstGearButton": Truck.DriveMode.GEAR1,
	"SecondGearButton": Truck.DriveMode.GEAR2,
	"DriveGearButton": Truck.DriveMode.DRIVE,
}

## Привод — тумблер: выкл (серый спрайт) = задний, вкл (оранжевый) = полный.
## Отдельного переднего привода нет (см. truck.set_drive_type).

## Узлы группы TripHudGroup/TopHUD — обновляет drive.gd (на заправке/погрузке скрыты).
var speed_readout: Label = null
var distance_readout: Label = null
var pause_menu_button: BaseButton = null
var money_readout: Label = null

signal map_requested
signal garage_requested

var _truck: Truck
var _drive_only := true
var _group := ButtonGroup.new()
var _root_ui: Control = null
var _drive_map_view: Control = null
var _garage_btn: BaseButton = null
var _drive_btn: BaseButton = null
var _gear_bindings: Array = []
var _transmission_box: Control = null
var _gear_knob: Control = null
var _map_btn: BaseButton = null
var _route_pointer: Control = null
var _route_start_trigger: Control = null
var _route_end_trigger: Control = null
var _gear_dragging := false
var _speed_needle_anchor: Control = null
var _rpm_needle_anchor: Control = null
var _fuel_needle_anchor: Control = null
var _speed_needle_sprite: Sprite2D = null
var _rpm_needle_sprite: Sprite2D = null
var _fuel_needle_sprite: Sprite2D = null
var _gear_readout: Label = null
var _cargo_weight_readout: Label = null
var _cargo_weight := 0.0

const SPEEDO_MAX_KMH := 220.0
const TACHO_MAX_RPM := 10000.0
const NEEDLE_ANGLE0 := -2.36
const NEEDLE_ANGLE1 := 2.36
const FUEL_ANGLE0 := -1.15
const FUEL_ANGLE1 := 1.15
const GAUGE_MARKER_NAMES := [
	"RpmStartMarker",
	"RpmEndMarker",
	"SpeedStartMarker",
	"SpeedEndMarker",
	"FuelStartMarker",
	"FuelEndMarker",
]
const TRANSMISSION_MODES := [
	Truck.DriveMode.PARK,
	Truck.DriveMode.REVERSE,
	Truck.DriveMode.DRIVE,
	Truck.DriveMode.GEAR1,
]
const TRANSMISSION_SLOT_NODES := {
	Truck.DriveMode.PARK: "GearParkSlot",
	Truck.DriveMode.REVERSE: "GearReverseSlot",
	Truck.DriveMode.DRIVE: "GearDriveSlot",
	Truck.DriveMode.GEAR1: "GearManualSlot",
	Truck.DriveMode.GEAR2: "GearManualSlot",
}
const TRANSMISSION_KNOB_FRAC := {
	Truck.DriveMode.PARK: 0.18,
	Truck.DriveMode.REVERSE: 0.39,
	Truck.DriveMode.DRIVE: 0.61,
	Truck.DriveMode.GEAR1: 0.83,
	Truck.DriveMode.GEAR2: 0.83,
}

## Привязывает HUD к грузовику. drive_only=false — прячем расстояние/паузу (заправка/погрузка).
func setup(truck: Truck, drive_only: bool = true) -> void:
	_truck = truck
	_drive_only = drive_only
	# M и Esc должны обрабатываться и тогда, когда открытая карта поставила поездку на паузу.
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_IGNORE  # клики ловят только кнопки, не фон панели
	_root_ui = _find_node("RootUI") as Control
	_setup_drive_map(drive_only)
	_build_gears()
	_build_pedals()
	_build_drive_type()
	_build_gauges()
	_hide_editor_markers()
	_setup_drive_only(drive_only)

## Полноэкранная карта поездки — узлы DriveMapView/GarageButton находятся прямо в
## drive_controls.tscn, поэтому фон и положение кнопки можно менять в редакторе.
func _setup_drive_map(drive_only: bool) -> void:
	_drive_map_view = _find_node("DriveMapView") as Control
	_map_btn = _find_button(["MapButton"])
	_garage_btn = _find_button(["GarageButton"])
	if _drive_map_view != null:
		_drive_map_view.visible = false
	if _root_ui != null:
		_root_ui.visible = true
	if _map_btn != null:
		_map_btn.visible = drive_only
		_map_btn.disabled = not drive_only
		_map_btn.focus_mode = Control.FOCUS_NONE
		_map_btn.toggle_mode = true
		_map_btn.set_pressed_no_signal(false)
		if drive_only and not _map_btn.pressed.is_connected(_emit_map_requested):
			_map_btn.pressed.connect(_emit_map_requested)
	if _garage_btn != null:
		_garage_btn.focus_mode = Control.FOCUS_NONE
		if not _garage_btn.pressed.is_connected(_emit_garage_requested):
			_garage_btn.pressed.connect(_emit_garage_requested)

## Подключает встроенные в drive_controls.tscn стрелки приборов к грузовику.
func _build_gauges() -> void:
	_speed_needle_anchor = _find_node("SpeedNeedle") as Control
	_rpm_needle_anchor = _find_node("RpmNeedle") as Control
	_fuel_needle_anchor = _find_node("FuelNeedle") as Control
	_speed_needle_sprite = _build_runtime_needle(_speed_needle_anchor, "RuntimeSpeedNeedle")
	_rpm_needle_sprite = _build_runtime_needle(_rpm_needle_anchor, "RuntimeRpmNeedle")
	_fuel_needle_sprite = _build_runtime_needle(_fuel_needle_anchor, "RuntimeFuelNeedle")
	_gear_readout = _find_node("CurrentGearLabel") as Label
	if _gear_readout == null:
		_gear_readout = _find_node("GearReadout") as Label
	_cargo_weight_readout = _find_node("CargoWeightLabel") as Label
	_update_cargo_weight_readout()

## Группа TripHudGroup/TopHUD: скорость/расстояние/карта. В поездке показываем и отдаём ссылки наружу;
## на заправке/погрузке прячем целиком.
func _setup_drive_only(drive_only: bool) -> void:
	money_readout = _find_node("MoneyLabel") as Label
	_update_money_readout()
	_route_pointer = _find_node("RoutePointer") as Control
	_route_start_trigger = _find_node("RouteStartTrigger") as Control
	_route_end_trigger = _find_node("RouteEndTrigger") as Control

	var group := _find_node("TripHudGroup") as Control
	if group != null:
		group.visible = drive_only
		if not drive_only:
			return
		speed_readout = group.get_node_or_null("SpeedLabel") as Label
		distance_readout = group.get_node_or_null("DistanceLabel") as Label
		pause_menu_button = group.get_node_or_null("PauseMenuButton") as BaseButton
		return

	var top_hud := _find_node("TopHUD") as Control
	if top_hud != null:
		top_hud.visible = drive_only
	if drive_only:
		pause_menu_button = _map_btn

func set_hud_visible(enabled: bool) -> void:
	if not enabled:
		_release_pointer_actions()
	visible = enabled
	if _root_ui != null:
		_root_ui.visible = enabled
	if _drive_map_view != null:
		_drive_map_view.visible = false
	if _map_btn != null:
		_map_btn.visible = enabled and _drive_only
		_map_btn.disabled = not enabled
		_map_btn.set_pressed_no_signal(false)
	for pedal in _pedals:
		var control := pedal[0] as Control
		if control != null:
			control.mouse_filter = Control.MOUSE_FILTER_STOP if enabled else Control.MOUSE_FILTER_IGNORE
	if _transmission_box != null:
		_transmission_box.mouse_filter = Control.MOUSE_FILTER_STOP if enabled else Control.MOUSE_FILTER_IGNORE

func show_drive_map() -> bool:
	if _drive_map_view == null or not _drive_only:
		return false
	_release_pointer_actions()
	if _root_ui != null:
		_root_ui.visible = false
	_drive_map_view.visible = true
	if _map_btn != null:
		_map_btn.visible = true
		_map_btn.disabled = false
		_map_btn.set_pressed_no_signal(true)
	return true

func hide_drive_map() -> void:
	if _drive_map_view != null:
		_drive_map_view.visible = false
	if _root_ui != null:
		_root_ui.visible = true
	if _map_btn != null:
		_map_btn.visible = _drive_only
		_map_btn.disabled = not _drive_only
		_map_btn.set_pressed_no_signal(false)

func is_drive_map_visible() -> bool:
	return _drive_map_view != null and _drive_map_view.visible

func update_route_progress(current_x: float, total_x: float) -> void:
	if _route_pointer == null or _route_start_trigger == null or _route_end_trigger == null:
		return
	var progress := clampf(current_x / maxf(total_x, 1.0), 0.0, 1.0)
	_route_pointer.position.x = lerpf(
		_route_start_trigger.position.x,
		_route_end_trigger.position.x,
		progress
	)

func set_cargo_weight(weight: float) -> void:
	_cargo_weight = maxf(weight, 0.0)
	_update_cargo_weight_readout()

func _emit_map_requested() -> void:
	map_requested.emit()

func _emit_garage_requested() -> void:
	garage_requested.emit()

## Кнопка-тумблер привода (задний ↔ полный). Узел-TextureButton в сцене (toggle_mode);
## вкл = полный, выкл = задний. Здесь только поведение.
func _build_drive_type() -> void:
	_drive_btn = _find_button(["DrivetrainButton", "AWDButton"])
	if _drive_btn == null:
		return
	_drive_btn.focus_mode = Control.FOCUS_NONE
	_drive_btn.toggle_mode = true
	_drive_btn.button_pressed = _truck.drive_wheels == "all"
	_drive_btn.toggled.connect(_on_drive_toggled)

func _on_drive_toggled(on: bool) -> void:
	_truck.set_drive_type("all" if on else "rear")

## Физические клавиши ПК дублируют экранные органы управления. Обрабатываем только
## одиночные нажатия, чтобы автоповтор клавиатуры не переключал привод несколько раз.
func _unhandled_input(event: InputEvent) -> void:
	if _truck == null or not visible:
		return
	if event is InputEventKey and (event as InputEventKey).echo:
		return
	var handled := true
	if event.is_action_pressed("gear_drive"):
		_set_drive_mode(Truck.DriveMode.DRIVE)
	elif event.is_action_pressed("gear_reverse"):
		_set_drive_mode(Truck.DriveMode.REVERSE)
	elif event.is_action_pressed("gear_park"):
		_set_drive_mode(Truck.DriveMode.PARK)
	elif event.is_action_pressed("toggle_awd"):
		var all_wheel_drive := _truck.drive_wheels != "all"
		if _drive_btn != null:
			_drive_btn.set_pressed_no_signal(all_wheel_drive)
		_on_drive_toggled(all_wheel_drive)
	elif event.is_action_pressed("toggle_map") and _drive_only:
		_emit_map_requested()
	elif event.is_action_pressed("back_close") and is_drive_map_visible():
		_emit_map_requested()
	else:
		handled = false
	if handled:
		get_viewport().set_input_as_handled()

## Селектор передач: кнопки-узлы (ParkGearButton/ReverseGearButton/FirstGearButton/SecondGearButton/DriveGearButton) в одну группу, поведение здесь.
func _build_gears() -> void:
	_gear_bindings.clear()
	for node_name in GEAR_NODES:
		var btn := _find_node(node_name) as BaseButton
		if btn == null:
			continue
		var mode: int = GEAR_NODES[node_name]
		btn.toggle_mode = true
		btn.button_group = _group
		btn.focus_mode = Control.FOCUS_NONE
		btn.pressed.connect(_set_drive_mode.bind(mode))
		_gear_bindings.append([btn, mode])
		if mode == _truck.drive_mode:
			btn.button_pressed = true
	_build_transmission_box()

func _set_drive_mode(mode: int, update_visual := true) -> void:
	if _truck.drive_mode == mode and not update_visual:
		return
	_truck.drive_mode = mode
	for binding in _gear_bindings:
		var btn := binding[0] as BaseButton
		if btn != null:
			btn.set_pressed_no_signal(binding[1] == mode)
	if update_visual:
		_update_transmission_visual()

func _build_transmission_box() -> void:
	_transmission_box = _find_node("TransmissionBox") as Control
	if _transmission_box == null:
		if _gear_bindings.is_empty():
			push_warning("drive_controls: селектор передач не найден в сцене")
		return
	_transmission_box.mouse_filter = Control.MOUSE_FILTER_STOP
	_transmission_box.gui_input.connect(_on_transmission_input)
	_gear_knob = _transmission_box.get_node_or_null("GearSelectorKnob") as Control
	_update_transmission_visual()

func _on_transmission_input(e: InputEvent) -> void:
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return
		if mb.pressed:
			_begin_transmission_drag(_event_local_y(e))
		else:
			_end_transmission_drag(_event_local_y(e))
		return
	if e is InputEventMouseMotion:
		if _gear_dragging:
			_drag_transmission_to(_event_local_y(e))
		return
	if e is InputEventScreenTouch:
		var touch := e as InputEventScreenTouch
		if touch.pressed:
			_begin_transmission_drag(_event_local_y(e))
		else:
			_end_transmission_drag(_event_local_y(e))
		return
	if e is InputEventScreenDrag:
		if _gear_dragging:
			_drag_transmission_to(_event_local_y(e))
		return

func _begin_transmission_drag(local_y: float) -> void:
	_gear_dragging = true
	_drag_transmission_to(local_y)

func _drag_transmission_to(local_y: float) -> void:
	if _gear_knob == null or _transmission_box == null:
		return
	if _gear_knob.size == Vector2.ZERO:
		_gear_knob.size = Vector2(75.0, 75.0)
	var center_y := clampf(local_y, _transmission_track_min_y(), _transmission_track_max_y())
	var center := Vector2(_transmission_track_x(), center_y)
	_gear_knob.position = center - _gear_knob.size * 0.5
	_set_drive_mode(_nearest_transmission_mode(center_y), false)

func _end_transmission_drag(local_y: float) -> void:
	if not _gear_dragging:
		return
	_gear_dragging = false
	var center_y := clampf(local_y, _transmission_track_min_y(), _transmission_track_max_y())
	_set_drive_mode(_nearest_transmission_mode(center_y))

func _update_transmission_visual() -> void:
	if _gear_knob == null or _transmission_box == null:
		return
	if _gear_knob.size == Vector2.ZERO:
		_gear_knob.size = Vector2(75.0, 75.0)
	var center := _transmission_slot_center(_truck.drive_mode)
	_gear_knob.position = center - _gear_knob.size * 0.5

func _event_local_y(e: InputEvent) -> float:
	var viewport_position := Vector2.ZERO
	if e is InputEventMouse:
		viewport_position = (e as InputEventMouse).position
	elif e is InputEventScreenTouch:
		viewport_position = (e as InputEventScreenTouch).position
	elif e is InputEventScreenDrag:
		viewport_position = (e as InputEventScreenDrag).position
	else:
		return _transmission_box.get_local_mouse_position().y
	# InputEvent.position задана в координатах viewport. CanvasLayer, stretch и DPI
	# меняют её связь с локальной геометрией селектора, поэтому преобразуем явно.
	return (_transmission_box.get_global_transform_with_canvas().affine_inverse() * viewport_position).y

func _transmission_track_min_y() -> float:
	var out := INF
	for mode in TRANSMISSION_MODES:
		out = minf(out, _transmission_slot_center(mode).y)
	return out

func _transmission_track_max_y() -> float:
	var out := -INF
	for mode in TRANSMISSION_MODES:
		out = maxf(out, _transmission_slot_center(mode).y)
	return out

func _transmission_track_x() -> float:
	var total := 0.0
	for mode in TRANSMISSION_MODES:
		total += _transmission_slot_center(mode).x
	return total / maxf(float(TRANSMISSION_MODES.size()), 1.0)

func _transmission_slot_center(mode: int) -> Vector2:
	var slot_name: String = TRANSMISSION_SLOT_NODES.get(mode, TRANSMISSION_SLOT_NODES[Truck.DriveMode.DRIVE])
	var slot := _transmission_box.get_node_or_null(slot_name) as Control
	if slot != null:
		return slot.position + slot.size * 0.5
	var frac: float = TRANSMISSION_KNOB_FRAC.get(mode, TRANSMISSION_KNOB_FRAC[Truck.DriveMode.DRIVE])
	return Vector2(_transmission_box.size.x * 0.73, _transmission_box.size.y * frac)

func _nearest_transmission_mode(local_y: float) -> int:
	var nearest_mode: int = TRANSMISSION_MODES[0]
	var nearest_dist := INF
	for mode in TRANSMISSION_MODES:
		var dist := absf(_transmission_slot_center(mode).y - local_y)
		if dist < nearest_dist:
			nearest_dist = dist
			nearest_mode = mode
	return nearest_mode

## Затемнение при нажатии (эффект «вдавливания») — отдельной «нажатой» картинки нет.
const PEDAL_PRESSED := Color(0.72, 0.72, 0.72)
## Имена узлов педалей в сцене drive_controls.tscn → input-действие. Позиции/размеры этих
## узлов правятся в редакторе; код их только подключает.
const PEDAL_NODES := {
	"BrakePedal": "brake",
	"GasPedal": "accelerate",
	"LeftPedal": "brake",
	"RightPedal": "accelerate",
}
## [CanvasItem, action] — _process по состоянию действия (клавиатура + тап) затемняет нажатую.
var _pedals: Array = []

## Подключает педали из сцены (тормоз слева, газ справа). Удержание (мышь/палец) или
## клавиатура жмут то же input-действие; нажатая педаль слегка затемняется.
func _build_pedals() -> void:
	for node_name in PEDAL_NODES:
		var area := _find_node(node_name) as Control
		if area == null:
			continue
		_wire_pedal(area, PEDAL_NODES[node_name])

func _wire_pedal(area: Control, action: String) -> void:
	area.mouse_filter = Control.MOUSE_FILTER_STOP  # ловит клик/тап (фон панели — IGNORE)
	# Жмём действие, ПОКА держим педаль указателем. Состояние нажатия запоминаем в
	# _ptr_held[action], чтобы гарантированно отпустить его при уводе пальца с педали
	# (mouse_exited) и при уходе со сцены (_exit_tree) — иначе Input.action_press
	# «протекает» (Input — глобальный синглтон) и в следующей сцене газ остаётся зажат.
	area.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT:
			if e.pressed:
				_press_pedal(action)
			else:
				_release_pedal(action))
	# Увели палец/мышь за пределы педали при зажатии — отпускаем (отпускание вне area
	# в gui_input не приходит).
	area.mouse_exited.connect(func() -> void: _release_pedal(action))
	var visual := area.get_node_or_null("PedalTexture") as CanvasItem
	if visual == null:
		visual = area
	_pedals.append([visual, action])

## Действия, нажатые указателем через педаль (action -> true). Нужны, чтобы отпустить
## ровно то, что мы зажали, и не трогать клавиатуру (она опрашивается физически каждый кадр).
var _ptr_held: Dictionary = {}

func _press_pedal(action: String) -> void:
	_ptr_held[action] = true
	Input.action_press(action, 1.0)

func _release_pedal(action: String) -> void:
	if not _ptr_held.get(action, false):
		return
	_ptr_held.erase(action)
	Input.action_release(action)

## При уходе со сцены отпускаем всё, что зажали указателем: change_scene_to_file
## освобождает панель ДО того, как грузовик новой сцены прочитает Input — газ не «протечёт».
func _exit_tree() -> void:
	_release_pointer_actions()

func _release_pointer_actions() -> void:
	for action in _ptr_held.keys():
		Input.action_release(action)
	_ptr_held.clear()

## Каждый кадр подсвечиваем педаль по реальному состоянию действия (клавиатура + тап):
## нажатая слегка затемняется.
func _process(_dt: float) -> void:
	for p in _pedals:
		var pressed: bool = Input.is_action_pressed(p[1])
		p[0].modulate = PEDAL_PRESSED if pressed else Color.WHITE
	_update_inline_gauges()
	_update_money_readout()
	if not _gear_dragging:
		_update_transmission_visual()

func _input(event: InputEvent) -> void:
	_update_transmission_drag_from_global_input(event)

func _update_transmission_drag_from_global_input(event: InputEvent) -> void:
	if not _gear_dragging or _transmission_box == null:
		return
	if event is InputEventMouseMotion:
		_drag_transmission_to((_transmission_box.get_global_transform().affine_inverse() \
				* (event as InputEventMouseMotion).position).y)
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed:
			_end_transmission_drag((_transmission_box.get_global_transform().affine_inverse() * mb.position).y)
	elif event is InputEventScreenDrag:
		_drag_transmission_to((_transmission_box.get_global_transform().affine_inverse() \
				* (event as InputEventScreenDrag).position).y)
	elif event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if not touch.pressed:
			_end_transmission_drag((_transmission_box.get_global_transform().affine_inverse() * touch.position).y)

func _update_money_readout() -> void:
	if money_readout != null:
		money_readout.text = "%d" % int(round(GameState.money))

func _update_inline_gauges() -> void:
	if _truck == null:
		return
	_set_needle(_speed_needle_anchor, _speed_needle_sprite, absf(_truck.ground_speed) / 10.0 / SPEEDO_MAX_KMH,
			_gauge_marker_angle(_speed_needle_anchor, "SpeedStartMarker", NEEDLE_ANGLE0),
			_gauge_marker_angle(_speed_needle_anchor, "SpeedEndMarker", NEEDLE_ANGLE1))
	_set_needle(_rpm_needle_anchor, _rpm_needle_sprite, _truck.engine_rpm / TACHO_MAX_RPM,
			_gauge_marker_angle(_rpm_needle_anchor, "RpmStartMarker", NEEDLE_ANGLE0),
			_gauge_marker_angle(_rpm_needle_anchor, "RpmEndMarker", NEEDLE_ANGLE1))
	_set_needle(_fuel_needle_anchor, _fuel_needle_sprite, GameState.fuel / maxf(_fuel_capacity(), 1.0),
			_gauge_marker_angle(_fuel_needle_anchor, "FuelStartMarker", FUEL_ANGLE0),
			_gauge_marker_angle(_fuel_needle_anchor, "FuelEndMarker", FUEL_ANGLE1))
	if _gear_readout != null:
		_gear_readout.text = _truck.gear_label()
	_update_cargo_weight_readout()

func _update_cargo_weight_readout() -> void:
	if _cargo_weight_readout != null:
		_cargo_weight_readout.text = Commodities.format_tons(_cargo_weight)

func _set_needle(anchor: Control, sprite: Sprite2D, value: float, angle0: float, angle1: float) -> void:
	if anchor == null or sprite == null:
		return
	sprite.position = _needle_parent_pivot(anchor)
	sprite.rotation = lerpf(angle0, angle1, clampf(value, 0.0, 1.0))

func _gauge_marker_angle(needle: Control, marker_name: String, fallback: float) -> float:
	if needle == null:
		return fallback
	var marker := _find_node(marker_name) as Control
	if marker == null:
		return fallback
	var pivot := needle.global_position + _needle_pivot(needle)
	var marker_center := marker.get_global_rect().position + marker.size * 0.5
	var v := marker_center - pivot
	if v.length_squared() < 0.001:
		return fallback
	return atan2(v.x, -v.y)

func _build_runtime_needle(anchor: Control, node_name: String) -> Sprite2D:
	if anchor == null:
		return null
	var texture_node := anchor as TextureRect
	if texture_node == null or texture_node.texture == null:
		return null
	anchor.visible = false
	var parent := anchor.get_parent()
	if parent == null:
		return null
	var sprite := parent.get_node_or_null(node_name) as Sprite2D
	if sprite == null:
		sprite = Sprite2D.new()
		sprite.name = node_name
		parent.add_child(sprite)
	sprite.texture = texture_node.texture
	sprite.centered = true
	sprite.position = _needle_parent_pivot(anchor)
	var scale_factor := anchor.size.y / maxf(float(texture_node.texture.get_height()), 1.0)
	sprite.scale = Vector2(scale_factor, scale_factor)
	sprite.offset = Vector2(0.0, (anchor.size.y * 0.5 - _needle_pivot(anchor).y) / maxf(scale_factor, 0.001))
	return sprite

func _needle_pivot(anchor: Control) -> Vector2:
	var marker := anchor.get_node_or_null("PivotMarker") as Control
	if marker != null:
		return marker.position + marker.size * 0.5
	return Vector2(anchor.size.x * 0.5, anchor.size.y * 0.92)

func _needle_parent_pivot(anchor: Control) -> Vector2:
	return anchor.position + _needle_pivot(anchor)

func _hide_editor_markers() -> void:
	for marker_name in GAUGE_MARKER_NAMES:
		var marker := _find_node(marker_name) as CanvasItem
		if marker != null:
			marker.visible = false

func _fuel_capacity() -> float:
	return float(GameState.effective_truck(GameState.selected_truck).get("fuel_capacity", 60.0))

func _find_node(node_name: String) -> Node:
	return find_child(node_name, true, false)

func _find_button(names: Array) -> BaseButton:
	for node_name in names:
		var btn := _find_node(node_name) as BaseButton
		if btn != null:
			return btn
	return null
