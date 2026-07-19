extends Control
## Экран «Сетевая игра» на PNG-макете из network_menu.tscn.
## Состояния:
##   • create  — видны CreatePanel и JoinTabButton;
##   • join    — видны CreateTabButton и JoinPanel;
##   • lobby   — виден LobbyPanel со списком имён игроков.

const TEXT_COLOR := Color(0.8784314, 0.6117647, 0.1764706)
const STATUS_COLOR := Color(1.0, 0.86, 0.38)
const DIM := Color(0.86, 0.86, 0.86)
const BRIGHT := Color(1.1, 1.1, 1.1)
const KEYBOARD_FIELD_MARGIN := 18.0

var _create_tab: TextureButton = null
var _join_tab: TextureButton = null
var _create_tab_hit_area: Control = null
var _join_tab_hit_area: Control = null
var _create_panel: Control = null
var _join_panel: Control = null
var _lobby_panel: Control = null
var _back_button: TextureButton = null
var _create_lobby_button: TextureButton = null
var _join_button: TextureButton = null
var _create_password_eye: TextureButton = null
var _join_password_eye: TextureButton = null
var _garage_button: TextureButton = null
var _server_address_label: Label = null
var _status: Label = null
var _password_warning: Label = null
var _players_template: Label = null
var _players_viewport: Control = null
var _player_list: VBoxContainer = null
var _scroll_track: Control = null
var _scroll_thumb: TextureButton = null
var _scroll_start_marker: Control = null
var _scroll_end_marker: Control = null
var _player_scroll_y := 0.0
var _scroll_dragging := false
var _scroll_drag_offset_y := 0.0
var _hovered_tab: TextureButton = null
var _keyboard_active_edit: LineEdit = null
var _keyboard_shifted_panel: Control = null
var _keyboard_panel_base_top := 0.0
var _keyboard_panel_base_bottom := 0.0
var _syncing_player_names := false

var _create_name_edit: LineEdit = null
var _create_port_edit: LineEdit = null
var _create_password_edit: LineEdit = null
var _join_name_edit: LineEdit = null
var _join_addr_edit: LineEdit = null
var _join_password_edit: LineEdit = null

func _ready() -> void:
	set_process(false)
	_bind_nodes()
	_build_inputs()
	_build_player_list()
	_build_status()
	_wire_buttons()

	Net.lobby_changed.connect(_refresh_lobby)
	Net.connected_ok.connect(_on_connected_ok)
	Net.connection_failed_signal.connect(_on_connection_failed)
	Net.connection_rejected_signal.connect(_on_connection_rejected)
	Net.server_left.connect(_on_server_left)

	if Net.is_online:
		_show_lobby()
	else:
		_show_create()

func _bind_nodes() -> void:
	_create_tab = get_node_or_null("Background/CreateTabButton") as TextureButton
	_join_tab = get_node_or_null("Background/JoinTabButton") as TextureButton
	_create_tab_hit_area = get_node_or_null("Background/CreateTabHitArea") as Control
	_join_tab_hit_area = get_node_or_null("Background/JoinTabHitArea") as Control
	_create_panel = get_node_or_null("Background/CreatePanel") as Control
	_join_panel = get_node_or_null("Background/JoinPanel") as Control
	_lobby_panel = get_node_or_null("Background/LobbyPanel") as Control
	_back_button = get_node_or_null("Background/BackButton") as TextureButton
	_create_lobby_button = get_node_or_null("Background/CreatePanel/CreateLobbyButton") as TextureButton
	_join_button = get_node_or_null("Background/JoinPanel/JoinButton") as TextureButton
	_create_password_eye = get_node_or_null("Background/CreatePanel/CreatePasswordVisibilityButton") as TextureButton
	_join_password_eye = get_node_or_null("Background/JoinPanel/JoinPasswordVisibilityButton") as TextureButton
	_garage_button = get_node_or_null("Background/LobbyPanel/GarageButton") as TextureButton
	_server_address_label = get_node_or_null("Background/LobbyPanel/ServerAddressLabel") as Label
	_password_warning = get_node_or_null("Background/PasswordWarningLabel") as Label
	_players_template = get_node_or_null("Background/LobbyPanel/PlayersTemplateLabel") as Label
	_scroll_track = get_node_or_null("Background/LobbyPanel/PlayerScrollTrack") as Control
	_scroll_thumb = get_node_or_null("Background/LobbyPanel/PlayerScrollTrack/PlayerScrollThumb") as TextureButton
	_scroll_start_marker = get_node_or_null("Background/LobbyPanel/PlayerScrollTrack/ScrollStartMarker") as Control
	_scroll_end_marker = get_node_or_null("Background/LobbyPanel/PlayerScrollTrack/ScrollEndMarker") as Control
	_set_password_warning("")
	_ignore_panel_mouse(_create_panel)
	_ignore_panel_mouse(_join_panel)
	_ignore_panel_mouse(_lobby_panel)
	_setup_tab_hit_area(_create_tab)
	_setup_tab_hit_area(_join_tab)
	_setup_tab_hit_area(_create_tab_hit_area)
	_setup_tab_hit_area(_join_tab_hit_area)

func _build_inputs() -> void:
	_create_name_edit = _line_edit_from_label("Background/CreatePanel/PlayerNameTemplate", Net.default_name())
	_create_port_edit = _line_edit_from_label("Background/CreatePanel/PortTemplate", str(Net.DEFAULT_PORT))
	_create_password_edit = _line_edit_from_label("Background/CreatePanel/PasswordTemplate", "", true)
	_join_name_edit = _line_edit_from_label("Background/JoinPanel/PlayerNameTemplate", Net.default_name())
	_join_addr_edit = _line_edit_from_label("Background/JoinPanel/ServerAddressTemplate", Net.suggested_host_endpoint())
	_join_password_edit = _line_edit_from_label("Background/JoinPanel/PasswordTemplate", "", true)
	_create_name_edit.max_length = Net.MAX_PLAYER_NAME_LENGTH
	_join_name_edit.max_length = Net.MAX_PLAYER_NAME_LENGTH
	_create_port_edit.max_length = 5
	_join_addr_edit.max_length = 255
	_create_password_edit.max_length = Net.MAX_PASSWORD_LENGTH
	_join_password_edit.max_length = Net.MAX_PASSWORD_LENGTH
	_wire_player_name_sync()
	_wire_password_eye(_create_password_eye, _create_password_edit)
	_wire_password_eye(_join_password_eye, _join_password_edit)
	_wire_password_warning_clear(_create_password_edit)
	_wire_password_warning_clear(_join_password_edit)
	_wire_keyboard_avoidance(_create_name_edit, _create_panel)
	_wire_keyboard_avoidance(_create_port_edit, _create_panel)
	_wire_keyboard_avoidance(_create_password_edit, _create_panel)
	_wire_keyboard_avoidance(_join_name_edit, _join_panel)
	_wire_keyboard_avoidance(_join_addr_edit, _join_panel)
	_wire_keyboard_avoidance(_join_password_edit, _join_panel)

## Имя игрока общее для вкладок «Создать» и «Подключиться».
func _wire_player_name_sync() -> void:
	if _create_name_edit == null or _join_name_edit == null:
		return
	_create_name_edit.text_changed.connect(func(value: String) -> void:
		_sync_player_name(_join_name_edit, value))
	_join_name_edit.text_changed.connect(func(value: String) -> void:
		_sync_player_name(_create_name_edit, value))

func _sync_player_name(target: LineEdit, value: String) -> void:
	if _syncing_player_names or target == null or target.text == value:
		return
	_syncing_player_names = true
	target.text = value
	_syncing_player_names = false

func _build_player_list() -> void:
	if _lobby_panel == null:
		return
	if _players_template != null:
		_players_viewport = Control.new()
		_players_viewport.name = "PlayerNamesViewport"
		_copy_control_layout(_players_template, _players_viewport)
		_players_viewport.clip_contents = true
		_players_viewport.mouse_filter = Control.MOUSE_FILTER_STOP
		_players_viewport.gui_input.connect(_on_player_viewport_gui_input)
		_players_viewport.resized.connect(_update_lobby_scroll)
		_lobby_panel.add_child(_players_viewport)
		_lobby_panel.move_child(_players_viewport, _players_template.get_index() + 1)
		_players_template.visible = false
	_player_list = VBoxContainer.new()
	_player_list.name = "PlayerNames"
	_player_list.position = Vector2.ZERO
	_player_list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_player_list.add_theme_constant_override("separation", 6)
	if _players_viewport != null:
		_players_viewport.add_child(_player_list)
	else:
		_player_list.layout_mode = 1
		_player_list.anchor_left = 0.5
		_player_list.anchor_top = 0.5
		_player_list.anchor_right = 0.5
		_player_list.anchor_bottom = 0.5
		_player_list.offset_left = -142.0
		_player_list.offset_top = -94.0
		_player_list.offset_right = 126.0
		_player_list.offset_bottom = 104.0
		_player_list.grow_horizontal = Control.GROW_DIRECTION_BOTH
		_player_list.grow_vertical = Control.GROW_DIRECTION_BOTH
		_lobby_panel.add_child(_player_list)
	_setup_lobby_scroll()

func _setup_lobby_scroll() -> void:
	# Линия — постоянная часть макета лобби; подвижный ползунок показываем только при переполнении.
	_set_visible(_scroll_track, true)
	if _scroll_thumb != null:
		var thumb_rect := _scroll_thumb.get_rect()
		_scroll_thumb.set_anchors_preset(Control.PRESET_TOP_LEFT, false)
		_scroll_thumb.offset_left = thumb_rect.position.x
		_scroll_thumb.offset_top = thumb_rect.position.y
		_scroll_thumb.offset_right = thumb_rect.position.x + thumb_rect.size.x
		_scroll_thumb.offset_bottom = thumb_rect.position.y + thumb_rect.size.y
		_scroll_thumb.focus_mode = Control.FOCUS_NONE
		_scroll_thumb.mouse_filter = Control.MOUSE_FILTER_STOP
		_apply_alpha_click_mask(_scroll_thumb)
		_scroll_thumb.gui_input.connect(_on_scroll_thumb_gui_input)
	_set_visible(_scroll_thumb, false)
	if _scroll_track != null:
		_scroll_track.mouse_filter = Control.MOUSE_FILTER_STOP
		_scroll_track.gui_input.connect(_on_scroll_track_gui_input)
		_scroll_track.resized.connect(_update_lobby_scroll)
	_set_visible(_scroll_start_marker, false)
	_set_visible(_scroll_end_marker, false)

func _input(event: InputEvent) -> void:
	if event is InputEventKey and (event as InputEventKey).echo:
		return
	if event.is_action_pressed("back_close"):
		Sfx.play("click")
		_on_back()
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("confirm"):
		Sfx.play("click")
		if _lobby_panel != null and _lobby_panel.visible:
			get_tree().change_scene_to_file("res://scenes/ui/garage.tscn")
		elif _join_panel != null and _join_panel.visible:
			_on_join()
		else:
			_on_host()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseMotion:
		_update_tab_hover(event.position)
	if _handle_tab_hit_area_input(event):
		return
	if not _scroll_dragging:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		_scroll_dragging = false
		_update_lobby_scroll()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion:
		_scroll_to_thumb_global_y(event.position.y)
		get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		_scroll_to_thumb_global_y(event.position.y)
		get_viewport().set_input_as_handled()
	elif event is InputEventScreenTouch and not event.pressed:
		_scroll_dragging = false
		_update_lobby_scroll()
		get_viewport().set_input_as_handled()

func _process(_delta: float) -> void:
	_update_keyboard_avoidance()

func _setup_tab_hit_area(control: Control) -> void:
	if control == null:
		return
	control.modulate = DIM
	control.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var button := control as BaseButton
	if button != null:
		button.focus_mode = Control.FOCUS_NONE
	else:
		control.visible = false

func _handle_tab_hit_area_input(event: InputEvent) -> bool:
	var point := Vector2.ZERO
	var pressed := false
	if event is InputEventMouseButton:
		pressed = event.pressed and event.button_index == MOUSE_BUTTON_LEFT
		point = event.position
		_update_tab_hover(point)
	elif event is InputEventScreenTouch:
		pressed = event.pressed
		point = event.position
	else:
		return false
	if not pressed:
		return false
	if _join_tab != null and _join_tab.visible and _tab_hit_contains(_join_tab_hit_area, _join_tab, point):
		Sfx.play("click")
		_show_join()
		get_viewport().set_input_as_handled()
		return true
	if _create_tab != null and _create_tab.visible and _tab_hit_contains(_create_tab_hit_area, _create_tab, point):
		Sfx.play("click")
		_show_create()
		get_viewport().set_input_as_handled()
		return true
	return false

func _tab_hit_contains(area: Control, fallback: Control, point: Vector2) -> bool:
	var hit_source := area if area != null else fallback
	return hit_source != null and hit_source.get_global_rect().has_point(point)

func _update_tab_hover(point: Vector2) -> void:
	var next_hover: TextureButton = null
	if _join_tab != null and _join_tab.visible and _tab_hit_contains(_join_tab_hit_area, _join_tab, point):
		next_hover = _join_tab
	elif _create_tab != null and _create_tab.visible and _tab_hit_contains(_create_tab_hit_area, _create_tab, point):
		next_hover = _create_tab
	if _hovered_tab == next_hover:
		return
	if _hovered_tab != null:
		_hovered_tab.modulate = DIM
	_hovered_tab = next_hover
	if _hovered_tab != null:
		_hovered_tab.modulate = BRIGHT

func _reset_tab_hover() -> void:
	if _hovered_tab != null:
		_hovered_tab.modulate = DIM
	_hovered_tab = null
	if _create_tab != null:
		_create_tab.modulate = DIM
	if _join_tab != null:
		_join_tab.modulate = DIM

func _build_status() -> void:
	var bg := get_node_or_null("Background") as Control
	if bg == null:
		return
	_status = Label.new()
	_status.name = "Status"
	_status.layout_mode = 1
	_status.anchor_left = 0.5
	_status.anchor_top = 1.0
	_status.anchor_right = 0.5
	_status.anchor_bottom = 1.0
	_status.offset_left = -360.0
	_status.offset_top = -118.0
	_status.offset_right = 360.0
	_status.offset_bottom = -80.0
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.add_theme_font_size_override("font_size", 22)
	_status.add_theme_color_override("font_color", STATUS_COLOR)
	_status.add_theme_color_override("font_outline_color", Color.BLACK)
	_status.add_theme_constant_override("outline_size", 4)
	bg.add_child(_status)

func _wire_buttons() -> void:
	_wire(_create_lobby_button, _on_host)
	_wire(_join_button, _on_join)
	_wire(_garage_button, func() -> void:
		get_tree().change_scene_to_file("res://scenes/ui/garage.tscn"))
	_wire(_back_button, _on_back)

func _wire(button: BaseButton, action: Callable, hover := true) -> void:
	if button == null:
		return
	button.focus_mode = Control.FOCUS_NONE
	_apply_alpha_click_mask(button)
	if hover:
		button.modulate = DIM
		button.mouse_entered.connect(func() -> void: button.modulate = BRIGHT)
		button.mouse_exited.connect(func() -> void: button.modulate = DIM)
	button.pressed.connect(func() -> void:
		Sfx.play("click")
		action.call())

# ── Состояния экрана ───────────────────────────────────────────────────────────
func _show_create() -> void:
	_reset_keyboard_avoidance()
	_reset_tab_hover()
	_scroll_dragging = false
	_set_password_warning("")
	_set_visible(_create_panel, true)
	_set_visible(_join_tab, true)
	_set_visible(_join_panel, false)
	_set_visible(_create_tab, false)
	_set_visible(_lobby_panel, false)
	_set_visible(_back_button, true)
	_update_tab_hover(get_viewport().get_mouse_position())

func _show_join() -> void:
	_reset_keyboard_avoidance()
	_reset_tab_hover()
	_scroll_dragging = false
	_set_password_warning("")
	_set_visible(_create_panel, false)
	_set_visible(_join_tab, false)
	_set_visible(_join_panel, true)
	_set_visible(_create_tab, true)
	_set_visible(_lobby_panel, false)
	_set_visible(_back_button, true)
	_update_tab_hover(get_viewport().get_mouse_position())

func _show_lobby() -> void:
	_reset_keyboard_avoidance()
	_reset_tab_hover()
	_scroll_dragging = false
	_set_password_warning("")
	_set_visible(_create_panel, false)
	_set_visible(_join_tab, false)
	_set_visible(_join_panel, false)
	_set_visible(_create_tab, false)
	_set_visible(_lobby_panel, true)
	_set_visible(_back_button, true)
	if _server_address_label != null:
		_server_address_label.text = Net.current_host_endpoint()
	_refresh_lobby()

func _set_visible(node: CanvasItem, visible: bool) -> void:
	if node != null:
		node.visible = visible

# ── Действия ───────────────────────────────────────────────────────────────────
func _on_host() -> void:
	Net.local_name = _player_name(_create_name_edit)
	var port := _parse_port(_create_port_edit.text, Net.DEFAULT_PORT)
	var password := _password(_create_password_edit)
	if not Net.is_valid_password(password):
		_set_status("")
		_set_password_warning("Пароль: от %d до %d символов" % [Net.MIN_PASSWORD_LENGTH, Net.MAX_PASSWORD_LENGTH])
		return
	_set_password_warning("")
	if Net.host_game(port, password):
		_set_status("")
		_show_lobby()
	else:
		_set_status("Не удалось создать игру на порту %d" % port)

func _on_join() -> void:
	Net.local_name = _player_name(_join_name_edit)
	var address := _join_addr_edit.text.strip_edges()
	var ip := address
	var port := Net.DEFAULT_PORT
	if address.contains(":"):
		var parts := address.split(":", false, 1)
		ip = parts[0].strip_edges()
		port = _parse_port(parts[1], Net.DEFAULT_PORT)
	if ip.is_empty():
		_set_status("Введите адрес хоста")
		return
	var password := _password(_join_password_edit)
	if not Net.is_valid_password(password):
		_set_status("")
		_set_password_warning("Пароль: от %d до %d символов" % [Net.MIN_PASSWORD_LENGTH, Net.MAX_PASSWORD_LENGTH])
		return
	_set_password_warning("")
	if Net.join_game(ip, port, password):
		_set_status("Подключение к %s:%d..." % [ip, port])
	else:
		_set_status("Не удалось начать подключение")

func _on_connected_ok() -> void:
	_set_status("")
	_show_lobby()

func _on_connection_failed() -> void:
	_set_status("Не удалось подключиться")
	_show_join()

func _on_connection_rejected() -> void:
	_set_status("Неверный пароль")
	_show_join()

func _on_server_left() -> void:
	_set_status("Хост завершил игру")
	_show_join()

func _on_back() -> void:
	if Net.is_online:
		Net.leave()
	get_tree().change_scene_to_file("res://scenes/ui/menu.tscn")

func _refresh_lobby() -> void:
	if _player_list == null or _lobby_panel == null or not _lobby_panel.visible:
		return
	# Линия скролла остаётся частью макета, а старый ползунок прячем до завершения раскладки.
	# _update_lobby_scroll вернёт ползунок, только если список действительно не помещается.
	_scroll_dragging = false
	_set_visible(_scroll_track, true)
	_set_visible(_scroll_thumb, false)
	for child in _player_list.get_children():
		# Убираем строку из VBox сразу: при серии lobby_changed в одном кадре queue_free()
		# ещё оставлял старые строки в расчёте высоты и ошибочно показывал ползунок.
		_player_list.remove_child(child)
		child.queue_free()
	for peer in Net.players:
		var info: Dictionary = Net.players[peer]
		var row := Label.new()
		row.text = str(info.get("name", "Игрок"))
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_apply_player_row_style(row)
		_player_list.add_child(row)
	_player_list.queue_sort()
	_update_lobby_scroll.call_deferred()

func _apply_player_row_style(row: Label) -> void:
	if _players_template != null:
		row.horizontal_alignment = _players_template.horizontal_alignment
		row.vertical_alignment = _players_template.vertical_alignment
		row.add_theme_font_override("font", _players_template.get_theme_font("font"))
		row.add_theme_font_size_override("font_size", _players_template.get_theme_font_size("font_size"))
		row.add_theme_color_override("font_color", _players_template.get_theme_color("font_color"))
	else:
		row.add_theme_font_size_override("font_size", 24)
		row.add_theme_color_override("font_color", TEXT_COLOR)
	row.add_theme_color_override("font_outline_color", Color.BLACK)
	row.add_theme_constant_override("outline_size", 3)

func _on_player_viewport_gui_input(event: InputEvent) -> void:
	_handle_scroll_wheel(event)

func _on_scroll_track_gui_input(event: InputEvent) -> void:
	if _handle_scroll_wheel(event):
		return
	if not _is_lobby_scroll_visible():
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		_scroll_to_thumb_local_y(event.position.y)
		_scroll_dragging = true
		_scroll_drag_offset_y = 0.0
		get_viewport().set_input_as_handled()

func _on_scroll_thumb_gui_input(event: InputEvent) -> void:
	if _handle_scroll_wheel(event):
		return
	if not _is_lobby_scroll_visible():
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_scroll_dragging = event.pressed
		if event.pressed:
			_scroll_drag_offset_y = event.position.y - (_scroll_thumb.size.y * 0.5)
			get_viewport().set_input_as_handled()
	elif event is InputEventScreenTouch:
		_scroll_dragging = event.pressed
		if event.pressed:
			_scroll_drag_offset_y = event.position.y - (_scroll_thumb.size.y * 0.5)
			get_viewport().set_input_as_handled()

func _handle_scroll_wheel(event: InputEvent) -> bool:
	if not _is_lobby_scroll_visible():
		return false
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			_scroll_players(-_scroll_step())
			get_viewport().set_input_as_handled()
			return true
		if event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			_scroll_players(_scroll_step())
			get_viewport().set_input_as_handled()
			return true
	return false

func _scroll_players(delta_y: float) -> void:
	_player_scroll_y = clampf(_player_scroll_y + delta_y, 0.0, _max_player_scroll_y())
	_update_lobby_scroll()

func _scroll_to_thumb_global_y(global_y: float) -> void:
	if _scroll_track == null:
		return
	var local := _scroll_track.get_global_transform().affine_inverse() * Vector2(0.0, global_y)
	_scroll_to_thumb_local_y(local.y - _scroll_drag_offset_y)

func _scroll_to_thumb_local_y(local_y: float) -> void:
	var max_scroll := _max_player_scroll_y()
	if max_scroll <= 0.0:
		return
	var start_y := _scroll_start_y()
	var end_y := _scroll_end_y()
	var travel := end_y - start_y
	if is_zero_approx(travel):
		return
	var ratio := clampf((local_y - start_y) / travel, 0.0, 1.0)
	_player_scroll_y = ratio * max_scroll
	_update_lobby_scroll()

func _update_lobby_scroll() -> void:
	if _player_list == null:
		return
	var viewport_height := _players_viewport.size.y if _players_viewport != null else _player_list.size.y
	var viewport_width := _players_viewport.size.x if _players_viewport != null else _player_list.size.x
	var content_height := _player_content_height()
	var max_scroll := maxf(content_height - viewport_height, 0.0)
	var has_overflow := max_scroll > 0.5
	_set_visible(_scroll_track, true)
	_set_visible(_scroll_thumb, has_overflow)
	if not has_overflow:
		_player_scroll_y = 0.0
	else:
		_player_scroll_y = clampf(_player_scroll_y, 0.0, max_scroll)
	_player_list.position = Vector2(0.0, -_player_scroll_y)
	_player_list.custom_minimum_size = Vector2(viewport_width, content_height)
	_player_list.size = Vector2(viewport_width, maxf(content_height, viewport_height))
	_update_scroll_thumb(max_scroll)

func _update_scroll_thumb(max_scroll: float) -> void:
	if _scroll_thumb == null:
		return
	if max_scroll <= 0.5:
		_set_thumb_center_y(_scroll_start_y())
		return
	var ratio := _player_scroll_y / max_scroll
	_set_thumb_center_y(lerpf(_scroll_start_y(), _scroll_end_y(), ratio))

func _set_thumb_center_y(center_y: float) -> void:
	if _scroll_thumb == null:
		return
	var thumb_height := _scroll_thumb.size.y
	var top := center_y - thumb_height * 0.5
	_scroll_thumb.offset_top = top
	_scroll_thumb.offset_bottom = top + thumb_height

func _player_content_height() -> float:
	if _player_list == null:
		return 0.0
	var child_count := _player_list.get_child_count()
	if child_count == 0:
		return 0.0
	var separation := float(_player_list.get_theme_constant("separation"))
	var height := 0.0
	for child in _player_list.get_children():
		var row := child as Control
		if row != null:
			height += row.get_combined_minimum_size().y
	return height + separation * float(maxi(child_count - 1, 0))

func _max_player_scroll_y() -> float:
	if _players_viewport == null:
		return 0.0
	return maxf(_player_content_height() - _players_viewport.size.y, 0.0)

func _is_lobby_scroll_visible() -> bool:
	return _scroll_thumb != null and _scroll_thumb.visible

func _scroll_step() -> float:
	if _player_list != null and _player_list.get_child_count() > 0:
		var first_row := _player_list.get_child(0) as Control
		if first_row != null:
			return first_row.get_combined_minimum_size().y + float(_player_list.get_theme_constant("separation"))
	return 32.0

func _scroll_start_y() -> float:
	return _marker_center_y(_scroll_start_marker, _scroll_thumb_center_y())

func _scroll_end_y() -> float:
	var fallback := _scroll_track.size.y - _scroll_thumb.size.y * 0.5 if _scroll_track != null and _scroll_thumb != null else _scroll_start_y()
	return _marker_center_y(_scroll_end_marker, fallback)

func _marker_center_y(marker: Control, fallback: float) -> float:
	if marker == null or _scroll_track == null:
		return fallback
	var center := marker.get_global_rect().get_center()
	var local := _scroll_track.get_global_transform().affine_inverse() * center
	return local.y

func _scroll_thumb_center_y() -> float:
	if _scroll_thumb == null:
		return 0.0
	return _scroll_thumb.position.y + _scroll_thumb.size.y * 0.5

# ── Помощники ─────────────────────────────────────────────────────────────────
func _line_edit_from_label(path: NodePath, text: String, secret := false) -> LineEdit:
	var src := get_node_or_null(path) as Label
	var edit := LineEdit.new()
	edit.text = text
	edit.secret = secret
	edit.focus_mode = Control.FOCUS_CLICK
	edit.mouse_filter = Control.MOUSE_FILTER_STOP
	edit.add_theme_color_override("font_color", TEXT_COLOR)
	edit.add_theme_color_override("caret_color", TEXT_COLOR)
	edit.add_theme_color_override("selection_color", Color(0.55, 0.35, 0.08, 0.45))
	if src != null:
		edit.name = "%sEdit" % src.name
		edit.layout_mode = src.layout_mode
		edit.anchor_left = src.anchor_left
		edit.anchor_top = src.anchor_top
		edit.anchor_right = src.anchor_right
		edit.anchor_bottom = src.anchor_bottom
		edit.offset_left = src.offset_left
		edit.offset_top = src.offset_top
		edit.offset_right = src.offset_right
		edit.offset_bottom = src.offset_bottom
		edit.grow_horizontal = src.grow_horizontal
		edit.grow_vertical = src.grow_vertical
		edit.add_theme_font_override("font", src.get_theme_font("font"))
		edit.add_theme_font_size_override("font_size", src.get_theme_font_size("font_size"))
		var parent := src.get_parent()
		src.visible = false
		parent.add_child(edit)
		parent.move_child(edit, src.get_index() + 1)
	else:
		add_child(edit)
	var empty_style := StyleBoxEmpty.new()
	edit.add_theme_stylebox_override("normal", empty_style)
	edit.add_theme_stylebox_override("focus", empty_style)
	edit.add_theme_stylebox_override("read_only", empty_style)
	return edit

func _wire_password_eye(button: TextureButton, edit: LineEdit) -> void:
	if button == null or edit == null:
		return
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.toggle_mode = true
	button.button_pressed = not edit.secret
	_apply_alpha_click_mask(button)
	_fit_password_edit_to_eye(edit, button)
	button.toggled.connect(func(show_password: bool) -> void:
		Sfx.play("click")
		edit.secret = not show_password)

func _fit_password_edit_to_eye(edit: LineEdit, button: TextureButton) -> void:
	if edit == null or button == null or edit.get_parent() != button.get_parent():
		return
	edit.offset_right = minf(edit.offset_right, button.offset_left - 8.0)

func _copy_control_layout(from_control: Control, to_control: Control) -> void:
	to_control.layout_mode = from_control.layout_mode
	to_control.anchor_left = from_control.anchor_left
	to_control.anchor_top = from_control.anchor_top
	to_control.anchor_right = from_control.anchor_right
	to_control.anchor_bottom = from_control.anchor_bottom
	to_control.offset_left = from_control.offset_left
	to_control.offset_top = from_control.offset_top
	to_control.offset_right = from_control.offset_right
	to_control.offset_bottom = from_control.offset_bottom
	to_control.grow_horizontal = from_control.grow_horizontal
	to_control.grow_vertical = from_control.grow_vertical
	to_control.size_flags_horizontal = from_control.size_flags_horizontal
	to_control.size_flags_vertical = from_control.size_flags_vertical

func _player_name(edit: LineEdit) -> String:
	var value := edit.text.strip_edges() if edit != null else ""
	return value if not value.is_empty() else Net.default_name()

func _password(edit: LineEdit) -> String:
	return edit.text.strip_edges() if edit != null else ""

func _parse_port(text: String, fallback: int) -> int:
	var value := text.strip_edges()
	if not value.is_valid_int():
		return fallback
	return clampi(int(value), 1, 65535)

func _set_status(text: String) -> void:
	if _status != null:
		_status.text = text

func _set_password_warning(text: String) -> void:
	if _password_warning == null:
		return
	_password_warning.text = text
	_password_warning.visible = not text.is_empty()

func _wire_password_warning_clear(edit: LineEdit) -> void:
	if edit == null:
		return
	edit.text_changed.connect(func(text: String) -> void:
		if not text.strip_edges().is_empty():
			_set_password_warning(""))

func _wire_keyboard_avoidance(edit: LineEdit, panel: Control) -> void:
	if edit == null or panel == null:
		return
	edit.focus_entered.connect(func() -> void:
		_activate_keyboard_avoidance(edit, panel))
	edit.focus_exited.connect(func() -> void:
		if _keyboard_active_edit == edit:
			_keyboard_active_edit = null
			_reset_keyboard_if_no_active_edit.call_deferred())

func _activate_keyboard_avoidance(edit: LineEdit, panel: Control) -> void:
	if _keyboard_shifted_panel != panel:
		_reset_keyboard_avoidance()
		_keyboard_shifted_panel = panel
		_keyboard_panel_base_top = panel.offset_top
		_keyboard_panel_base_bottom = panel.offset_bottom
	_keyboard_active_edit = edit
	set_process(true)
	_update_keyboard_avoidance.call_deferred()

func _reset_keyboard_avoidance() -> void:
	if _keyboard_shifted_panel != null:
		_keyboard_shifted_panel.offset_top = _keyboard_panel_base_top
		_keyboard_shifted_panel.offset_bottom = _keyboard_panel_base_bottom
	_keyboard_active_edit = null
	_keyboard_shifted_panel = null
	set_process(false)

func _reset_keyboard_if_no_active_edit() -> void:
	if _keyboard_active_edit == null:
		_reset_keyboard_avoidance()

func _update_keyboard_avoidance() -> void:
	if _keyboard_active_edit == null or _keyboard_shifted_panel == null:
		set_process(false)
		return
	var keyboard_height := float(DisplayServer.virtual_keyboard_get_height())
	if keyboard_height <= 0.0:
		_set_keyboard_panel_shift(0.0)
		return
	_set_keyboard_panel_shift(0.0)
	# Android сообщает высоту клавиатуры в экранных пикселях, а offsets панели заданы
	# в координатах CanvasItem. Считаем перекрытие на экране и переводим только готовый
	# сдвиг обратно в координаты панели.
	var window_height := float(DisplayServer.window_get_size().y)
	var keyboard_top_screen := window_height - keyboard_height
	var edit_screen_transform := _keyboard_active_edit.get_screen_transform()
	var edit_bottom_screen := (
		edit_screen_transform * Vector2(0.0, _keyboard_active_edit.size.y)
	).y
	var screen_scale_y := maxf(edit_screen_transform.y.length(), 0.001)
	var margin_screen := KEYBOARD_FIELD_MARGIN * screen_scale_y
	var wanted_shift_screen := keyboard_top_screen - margin_screen - edit_bottom_screen
	var shift_canvas := minf(wanted_shift_screen, 0.0) / screen_scale_y
	_set_keyboard_panel_shift(shift_canvas)

func _set_keyboard_panel_shift(shift_y: float) -> void:
	if _keyboard_shifted_panel == null:
		return
	_keyboard_shifted_panel.offset_top = _keyboard_panel_base_top + shift_y
	_keyboard_shifted_panel.offset_bottom = _keyboard_panel_base_bottom + shift_y

func _ignore_panel_mouse(panel: Control) -> void:
	if panel != null:
		panel.mouse_filter = Control.MOUSE_FILTER_IGNORE

func _apply_alpha_click_mask(button: BaseButton) -> void:
	var texture_button := button as TextureButton
	if texture_button == null or texture_button.texture_normal == null:
		return
	var image := texture_button.texture_normal.get_image()
	if image == null:
		return
	var mask := BitMap.new()
	mask.create_from_image_alpha(image, 0.1)
	texture_button.texture_click_mask = mask
