extends Control
## Гараж на готовой Control-сцене: макет живёт в garage.tscn, скрипт только
## подключает кнопки, обновляет деньги/прокачку и временно оставляет доступным Dodge.

const TEX_INFO_OFF := preload("res://sprites/ui/common/info_button_off.png")
const TEX_INFO_ON := preload("res://sprites/ui/common/info_button_on.png")
const TEX_BAR_OFF := preload("res://sprites/garage/upgrade_bar_off.png")
const TEX_BAR_ON := preload("res://sprites/garage/upgrade_bar_on.png")
const UPGRADE_PREFIX := {
	"engine": "Engine",
	"speed": "Transmission",
	"tank": "Fuel",
}

@onready var _money_panel: TextureRect = get_node_or_null("GarageBackground/MoneyPanel") as TextureRect
@onready var _money_label: Label = get_node_or_null("GarageBackground/MoneyPanel/MoneyLabel") as Label
@onready var _info_button: TextureButton = get_node_or_null("GarageBackground/InfoButton") as TextureButton
@onready var _prev_button: TextureButton = get_node_or_null("GarageBackground/PreviousTruckButton") as TextureButton
@onready var _next_button: TextureButton = get_node_or_null("GarageBackground/NextTruckButton") as TextureButton
@onready var _back_button: TextureButton = get_node_or_null("GarageBackground/BackButton") as TextureButton
@onready var _go_button: TextureButton = get_node_or_null("GarageBackground/GoButton") as TextureButton
@onready var _upgrade_list: Control = get_node_or_null("GarageBackground/UpgradeList") as Control
@onready var _cars: Control = get_node_or_null("GarageBackground/Cars") as Control
@onready var _dodge_preview: Control = get_node_or_null("GarageBackground/Cars/DodgePreview") as Control
@onready var _trailer_preview: Control = get_node_or_null("GarageBackground/Trailer") as Control
@onready var _modal_dimmer: ColorRect = find_child("ModalDimmer", true, false) as ColorRect
@onready var _confirm_dialog: Control = find_child("UpgradeConfirmDialog", true, false) as Control
@onready var _confirm_label: Label = find_child("UpgradeConfirmLabel", true, false) as Label
@onready var _confirm_button: TextureButton = find_child("ConfirmUpgradeButton", true, false) as TextureButton
@onready var _cancel_button: TextureButton = find_child("CancelUpgradeButton", true, false) as TextureButton
@onready var _info_dialog: Control = find_child("VehicleInfoDialog", true, false) as Control
@onready var _info_label: Label = find_child("VehicleInfoLabel", true, false) as Label

var _info_open := false
var _trailer_mode := false
var _trailer_id := ""
var _pending_upgrade_id := ""
var _upgrade_buttons: Dictionary = {}
var _upgrade_cost_labels: Dictionary = {}
var _upgrade_bars: Dictionary = {}

func _ready() -> void:
	_force_available_vehicle()
	GameState.ensure_fuel()
	GameState.save_game()
	_configure_scene_hud()
	_cache_upgrade_nodes()
	_wire_buttons()
	_set_single_vehicle_mode()
	_set_info_open(false)
	_set_trailer_mode(false)
	_refresh()

func _force_available_vehicle() -> void:
	var first := VehicleDB.first_available_truck_id()
	if not VehicleDB.is_truck_available(GameState.selected_truck):
		GameState.selected_truck = first
		GameState.selected_trailer = ""
		GameState.fuel = -1.0
		GameState.clear_cargo()
		GameState.save_game()

func _cache_upgrade_nodes() -> void:
	for up_id in UPGRADE_PREFIX:
		var prefix := str(UPGRADE_PREFIX[up_id])
		var button := find_child("%sUpgradeButton" % prefix, true, false) as TextureButton
		var cost_label := find_child("%sCostLabel" % prefix, true, false) as Label
		var bars_root := find_child("%sUpgradeBars" % prefix, true, false)
		var bars: Array[TextureRect] = []
		if bars_root != null:
			for child in bars_root.get_children():
				var bar := child as TextureRect
				if bar != null:
					bars.append(bar)
		_upgrade_buttons[up_id] = button
		_upgrade_cost_labels[up_id] = cost_label
		_upgrade_bars[up_id] = bars

func _configure_scene_hud() -> void:
	var background := get_node_or_null("GarageBackground") as Control
	if background != null:
		background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for marker_name in ["TruckHitchMarker", "TrailerHitchMarker"]:
		var marker := find_child(marker_name, true, false) as CanvasItem
		if marker != null:
			marker.visible = false
	if _money_panel != null:
		_money_panel.visible = true
		_money_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _money_label != null:
		_money_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_set_mouse_filter_recursive(_dodge_preview, Control.MOUSE_FILTER_IGNORE)
	_set_mouse_filter_recursive(_trailer_preview, Control.MOUSE_FILTER_IGNORE)
	_set_mouse_filter_recursive(_info_dialog, Control.MOUSE_FILTER_STOP)

func _wire_buttons() -> void:
	_wire_texture_button(_back_button, _on_back_pressed)
	_wire_texture_button(_go_button, _on_go_pressed)
	_wire_texture_button(_info_button, func() -> void:
		_set_info_open(not _info_open))
	_wire_texture_button(_confirm_button, _confirm_upgrade)
	_wire_texture_button(_cancel_button, _hide_confirm)

	for up_id in _upgrade_buttons:
		var button := _upgrade_buttons[up_id] as TextureButton
		_wire_texture_button(button, func(id := str(up_id)) -> void:
			_show_confirm(id))

func _wire_texture_button(button: TextureButton, action: Callable) -> void:
	if button == null:
		return
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_entered.connect(func() -> void:
		if not button.disabled:
			button.modulate = Color(1.08, 1.08, 1.08))
	button.mouse_exited.connect(func() -> void:
		button.modulate = Color.WHITE if not button.disabled else Color(0.62, 0.62, 0.62, 0.82))
	button.pressed.connect(func() -> void:
		Sfx.play("click")
		action.call())

func _set_mouse_filter_recursive(node: Node, filter: int) -> void:
	if node == null:
		return
	var control := node as Control
	if control != null:
		control.mouse_filter = filter
	for child in node.get_children():
		_set_mouse_filter_recursive(child, filter)

func _set_single_vehicle_mode() -> void:
	for button in [_prev_button, _next_button]:
		if button != null:
			button.visible = false
			button.disabled = true
	if _dodge_preview != null:
		_dodge_preview.visible = GameState.selected_truck == "dodge"
	_hide_confirm()

func _on_back_pressed() -> void:
	if _trailer_mode:
		_set_trailer_mode(false)
		return
	get_tree().change_scene_to_file("res://scenes/ui/menu.tscn")

func _on_go_pressed() -> void:
	if not _trailer_mode:
		_set_trailer_mode(true)
		return
	GameState.garage_shown = true
	GameState.selected_trailer = _trailer_id
	Net.set_local_vehicle(GameState.selected_truck, GameState.selected_trailer)
	GameState.save_game()
	get_tree().change_scene_to_file("res://scenes/gameplay/map.tscn")

func _set_trailer_mode(enabled: bool) -> void:
	if enabled and not _trailer_mode:
		_set_info_open(false)
	_trailer_mode = enabled
	_hide_confirm()
	if enabled:
		_trailer_id = VehicleDB.trailer_for_truck(
			GameState.selected_truck,
			GameState.selected_trailer
		)
		if _trailer_id == "" and VehicleDB.TRAILERS.has("dodge_utility"):
			_trailer_id = "dodge_utility"
		GameState.selected_trailer = _trailer_id
		Net.set_local_vehicle(GameState.selected_truck, GameState.selected_trailer)

	if _cars != null:
		_cars.visible = not enabled
	if _trailer_preview != null:
		_trailer_preview.visible = enabled
	if _info_button != null:
		_info_button.visible = not enabled
		_info_button.disabled = enabled
	if _upgrade_list != null:
		_upgrade_list.visible = not enabled and not _info_open
	if _info_dialog != null:
		_info_dialog.visible = enabled or _info_open
	_refresh_info_text()

func _refresh() -> void:
	_force_available_vehicle()
	if _money_label != null:
		_money_label.text = "%d" % int(round(GameState.money))
	for up_id in UPGRADE_PREFIX.keys():
		_refresh_upgrade(str(up_id))
	_refresh_info_text()

func _refresh_upgrade(up_id: String) -> void:
	var button := _upgrade_buttons.get(up_id) as TextureButton
	var cost_label := _upgrade_cost_labels.get(up_id) as Label
	var bars: Array = _upgrade_bars.get(up_id, [])
	var tid := GameState.selected_truck
	var level := GameState.upgrade_level(tid, up_id)
	var maxed := GameState.upgrade_maxed(tid, up_id)
	var afford := GameState.can_buy_upgrade(tid, up_id)

	if button != null:
		button.disabled = maxed or not afford
		button.tooltip_text = str(GameState.UPGRADES[up_id]["hint"])
		button.modulate = Color.WHITE if not button.disabled else Color(0.62, 0.62, 0.62, 0.82)
	if cost_label != null:
		cost_label.text = "MAX" if maxed else "%d ₽" % GameState.upgrade_cost(tid, up_id)
		cost_label.add_theme_color_override("font_color", Color(0.95, 0.68, 0.18) if afford or maxed else Color(0.95, 0.35, 0.25))

	var filled := 0
	if not bars.is_empty():
		filled = clampi(level, 0, bars.size())
	for i in bars.size():
		var bar := bars[i] as TextureRect
		if bar != null:
			bar.texture = TEX_BAR_ON if i < filled else TEX_BAR_OFF

func _set_info_open(open: bool) -> void:
	if _trailer_mode:
		return
	_info_open = open
	if _info_open:
		_hide_confirm()
	if _info_button != null:
		_info_button.texture_normal = TEX_INFO_ON if _info_open else TEX_INFO_OFF
		_info_button.texture_hover = TEX_INFO_ON
		_info_button.texture_pressed = TEX_INFO_ON
	if _upgrade_list != null:
		_upgrade_list.visible = not _info_open
	_refresh_info_text()
	if _info_dialog != null:
		_info_dialog.visible = _info_open

func _refresh_info_text() -> void:
	if _info_label == null:
		return
	if not _trailer_mode:
		_info_label.text = VehicleDB.spec_summary(GameState.selected_truck, GameState.selected_trailer)
		return
	if not VehicleDB.TRAILERS.has(_trailer_id):
		_info_label.text = "Прицеп не выбран"
		return
	var trailer: Dictionary = VehicleDB.TRAILERS[_trailer_id]
	_info_label.text = "%s\nВместимость: %d т\nНазначение: %s" % [
		str(trailer.get("name", "Прицеп")),
		int(trailer.get("capacity", 0)),
		str(trailer.get("cargo", "Груз")),
	]

func _show_confirm(up_id: String) -> void:
	var tid := GameState.selected_truck
	if not GameState.can_buy_upgrade(tid, up_id):
		return
	_pending_upgrade_id = up_id
	if _confirm_label != null:
		_confirm_label.text = "Стоимость улучшения: %d ₽\nВы уверены?" % GameState.upgrade_cost(tid, up_id)
	if _modal_dimmer != null:
		_modal_dimmer.visible = true
	if _confirm_dialog != null:
		_confirm_dialog.visible = true

func _confirm_upgrade() -> void:
	if _pending_upgrade_id == "":
		_hide_confirm()
		return
	var tid := GameState.selected_truck
	if GameState.buy_upgrade(tid, _pending_upgrade_id):
		_hide_confirm()
		_refresh()

func _hide_confirm() -> void:
	_pending_upgrade_id = ""
	if _modal_dimmer != null:
		_modal_dimmer.visible = false
	if _confirm_dialog != null:
		_confirm_dialog.visible = false

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and (event as InputEventKey).echo:
		return
	if event.is_action_pressed("back_close"):
		Sfx.play("click")
		if _confirm_dialog != null and _confirm_dialog.visible:
			_hide_confirm()
		elif _info_open:
			_set_info_open(false)
		else:
			_on_back_pressed()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("confirm") and _confirm_dialog != null and _confirm_dialog.visible:
		Sfx.play("click")
		_confirm_upgrade()
		get_viewport().set_input_as_handled()
