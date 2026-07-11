extends Control
## Экран штатного прицепа в том же гараже, но без карточек улучшений.

@onready var _background: Control = get_node_or_null("GarageBackground") as Control
@onready var _preview: Node2D = get_node_or_null("GarageBackground/VehiclePreview") as Node2D
@onready var _info_button: TextureButton = get_node_or_null("GarageBackground/InfoButton") as TextureButton
@onready var _go_button: TextureButton = get_node_or_null("GarageBackground/GoButton") as TextureButton
@onready var _back_button: TextureButton = get_node_or_null("GarageBackground/BackButton") as TextureButton
@onready var _money_panel: Control = get_node_or_null("GarageBackground/MoneyPanel") as Control
@onready var _money_label: Label = get_node_or_null("GarageBackground/MoneyPanel/MoneyLabel") as Label
@onready var _info_dimmer: ColorRect = get_node_or_null("GarageBackground/InfoDimmer") as ColorRect
@onready var _info_panel: Control = get_node_or_null("GarageBackground/TrailerInfoPanel") as Control
@onready var _info_label: Label = get_node_or_null("GarageBackground/TrailerInfoPanel/TrailerInfoLabel") as Label
@onready var _close_info_button: TextureButton = get_node_or_null("GarageBackground/TrailerInfoPanel/CloseInfoButton") as TextureButton

var _trailer_id := ""

func _ready() -> void:
	_trailer_id = VehicleDB.trailer_for_truck(
		GameState.selected_truck,
		GameState.selected_trailer
	)
	if _trailer_id == "" and VehicleDB.TRAILERS.has("dodge_utility"):
		_trailer_id = "dodge_utility"
	GameState.selected_trailer = _trailer_id
	Net.set_local_vehicle(GameState.selected_truck, GameState.selected_trailer)
	_configure_scene()
	_wire_buttons()
	_build_preview()
	_refresh()
	resized.connect(_position_preview)
	_position_preview()

func _configure_scene() -> void:
	if _background != null:
		_background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	SafeArea.track(_info_button, SafeArea.LEFT | SafeArea.TOP, 8.0)
	SafeArea.track(_back_button, SafeArea.LEFT | SafeArea.BOTTOM, 8.0)
	SafeArea.track(_go_button, SafeArea.RIGHT | SafeArea.BOTTOM, 8.0)
	SafeArea.track(_money_panel, SafeArea.RIGHT | SafeArea.TOP, 8.0)

func _wire_buttons() -> void:
	_wire(_back_button, func() -> void:
		get_tree().change_scene_to_file("res://scenes/ui/garage.tscn"))
	_wire(_go_button, func() -> void:
		GameState.garage_shown = true
		GameState.save_game()
		get_tree().change_scene_to_file("res://scenes/gameplay/map.tscn"))
	_wire(_info_button, _show_info)
	_wire(_close_info_button, _hide_info)
	if _info_dimmer != null:
		_info_dimmer.gui_input.connect(func(event: InputEvent) -> void:
			if event is InputEventMouseButton and event.pressed:
				_hide_info()
			elif event is InputEventScreenTouch and event.pressed:
				_hide_info())

func _wire(button: TextureButton, action: Callable) -> void:
	if button == null:
		return
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_entered.connect(func() -> void: button.modulate = Color(1.08, 1.08, 1.08))
	button.mouse_exited.connect(func() -> void: button.modulate = Color.WHITE)
	button.pressed.connect(func() -> void:
		Sfx.play("click")
		action.call())

func _build_preview() -> void:
	if _preview == null:
		return
	for child in _preview.get_children():
		child.queue_free()
	if _trailer_id != "":
		VehicleDB.build_trailer(_preview, _trailer_id)
	VehicleDB.build_vehicle(_preview, GameState.selected_truck, "")

func _position_preview() -> void:
	if _preview == null:
		return
	var design_scale := minf(size.x / 1152.0, size.y / 648.0)
	_preview.position = Vector2(size.x * 0.61, size.y * 0.66)
	_preview.scale = Vector2.ONE * 1.7 * design_scale

func _refresh() -> void:
	if _money_label != null:
		_money_label.text = "%d" % int(round(GameState.money))
	if _info_label == null or not VehicleDB.TRAILERS.has(_trailer_id):
		return
	var trailer: Dictionary = VehicleDB.TRAILERS[_trailer_id]
	_info_label.text = "%s\nВместимость: %d т\nНазначение: %s" % [
		str(trailer["name"]),
		int(trailer["capacity"]),
		str(trailer["cargo"]),
	]

func _show_info() -> void:
	if _info_dimmer != null:
		_info_dimmer.visible = true
	if _info_panel != null:
		_info_panel.visible = true

func _hide_info() -> void:
	if _info_dimmer != null:
		_info_dimmer.visible = false
	if _info_panel != null:
		_info_panel.visible = false
