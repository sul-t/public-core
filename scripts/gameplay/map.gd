extends Control
## Сценовая карта на пять точек. Клик по текущей точке открывает действия точки,
## клик по соседней точке запускает маршрут. Дороги через город асфальтовые,
## прямые промышленные маршруты — грунтовые.

signal close_requested

var view_only := false
var embedded := false

const DEFAULT_NODE := "Город"
const MAP_DESIGN_SIZE := Vector2(1152.0, 648.0)
const LEGACY_NODE_NAMES := {
	"Гараж": "Город",
	"Уголь": "Угольная шахта",
	"Шахта": "Железная шахта",
	"Склад": "Город",
	"Перевал": "Город",
	"Деревня": "Город",
	"Порт": "Город",
	"Печь": "Металлургический завод",
}

const NODE_BUTTONS := {
	"Город": "CityNodeButton",
	"Заправка": "FuelStationNodeButton",
	"Железная шахта": "IronMineNodeButton",
	"Угольная шахта": "CoalMineNodeButton",
	"Металлургический завод": "FurnaceNodeButton",
}

const NODES := {
	"Город": {
		"button": "CityNodeButton",
		"demands": ["steel"],
		"price_per_ton": {"steel": 1475.0},
		"garage": true,
	},
	"Заправка": {
		"button": "FuelStationNodeButton",
		"fuel": true,
	},
	"Железная шахта": {
		"button": "IronMineNodeButton",
		"produces": "iron_ore",
	},
	"Угольная шахта": {
		"button": "CoalMineNodeButton",
		"produces": "coal",
	},
	"Металлургический завод": {
		"button": "FurnaceNodeButton",
		"demands": ["coal", "iron_ore"],
		# Та же физическая партия после перехода на тонны сохраняет баланс цепочки:
		# 2.5 т × 80 + 1.8 т × 116.666… + 0.4 т × 1475 = 1000 ₽.
		"price_per_ton": {"coal": 80.0, "iron_ore": 35.0 / 0.3},
		"recipe": {
			"inputs": {"coal": 2.5, "iron_ore": 1.8},
			"output": "steel",
			"output_tons": 0.4,
		},
		"produces": "steel",
	},
}

## Для производственных точек используются отдельные авторские панели из map.tscn.
## Пути кнопок различаются, потому что у завода две операции, а у шахт и города — одна.
const NODE_PANELS := {
	"Металлургический завод": {
		"path": "MapContent/SteelMillInfoPanel",
		"load_button": "Actions/LoadButton",
		"unload_button": "Actions/UnloadButton",
	},
	"Угольная шахта": {
		"path": "MapContent/CoalMineInfoPanel",
		"load_button": "Actions/LoadButton",
	},
	"Железная шахта": {
		"path": "MapContent/IronMineInfoPanel",
		"load_button": "Actions/LoadButton",
	},
	"Город": {
		"path": "MapContent/CityInfoPanel",
		"unload_button": "Actions/UnloadButton",
	},
}

const EDGES := [
	{ "a": "Город", "b": "Заправка", "length": 6000.0, "surface": "asphalt" },
	{ "a": "Город", "b": "Железная шахта", "length": 8000.0, "hilly": true, "surface": "asphalt" },
	{ "a": "Город", "b": "Угольная шахта", "length": 11000.0, "surface": "asphalt" },
	{ "a": "Город", "b": "Металлургический завод", "length": 9000.0, "surface": "asphalt" },
	{ "a": "Угольная шахта", "b": "Металлургический завод", "length": 6500.0, "surface": "mud" },
	{ "a": "Угольная шахта", "b": "Заправка", "length": 9500.0, "surface": "mud" },
	{ "a": "Железная шахта", "b": "Металлургический завод", "length": 9500.0, "hilly": true, "surface": "mud" },
	{ "a": "Заправка", "b": "Железная шахта", "length": 5000.0, "surface": "mud" },
]

@onready var _map_content: Control = get_node_or_null("MapContent") as Control
@onready var _money_panel: TextureRect = get_node_or_null("MoneyPanel") as TextureRect
@onready var _money_label: Label = get_node_or_null("MoneyPanel/MoneyLabel") as Label
@onready var _back_button: TextureButton = get_node_or_null("BackButton") as TextureButton

var _node_buttons: Dictionary = {}
var _node_panels: Dictionary = {}
var _panel_node := ""

func _ready() -> void:
	view_only = view_only or GameState.map_view_only
	_normalize_current_node()
	_fit_map_content()
	if not resized.is_connected(_fit_map_content):
		resized.connect(_fit_map_content)

	if embedded:
		_build_embedded_background()

	_cache_node_buttons()
	_configure_scene_hud()
	_configure_node_panels()
	_refresh_money()
	_refresh_nodes()

	if view_only:
		_build_view_controls()
	elif _node_has_deliverable(GameState.current_node):
		_open_node_dialog(GameState.current_node)

## Фон и точки карты используют единую авторскую систему координат 1152x648.
## На экранах другого формата весь слой масштабируется одинаково и обрезается по краям,
## поэтому кликабельные кольца не съезжают относительно значков на изображении.
func _fit_map_content() -> void:
	if _map_content == null:
		return
	var available_size := size
	if available_size.x <= 0.0 or available_size.y <= 0.0:
		available_size = get_viewport_rect().size
	var cover_scale := maxf(
		available_size.x / MAP_DESIGN_SIZE.x,
		available_size.y / MAP_DESIGN_SIZE.y
	)
	_map_content.scale = Vector2.ONE * cover_scale
	_map_content.position = (available_size - MAP_DESIGN_SIZE * cover_scale) * 0.5

func _normalize_current_node() -> void:
	var current := str(GameState.current_node)
	if LEGACY_NODE_NAMES.has(current):
		current = str(LEGACY_NODE_NAMES[current])
	if not NODES.has(current):
		current = DEFAULT_NODE
	if current != GameState.current_node:
		GameState.current_node = current
		GameState.save_game()

func _cache_node_buttons() -> void:
	for node_name in NODE_BUTTONS:
		var button_name := str(NODE_BUTTONS[node_name])
		var button := find_child(button_name, true, false) as TextureButton
		if button == null:
			push_warning("map.gd: не найден узел карты %s" % button_name)
			continue
		button.pivot_offset = button.size * 0.5
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(_on_node_pressed.bind(str(node_name)))
		button.mouse_entered.connect(func(btn := button) -> void:
			if not btn.disabled:
				btn.scale = Vector2(1.08, 1.08))
		button.mouse_exited.connect(func(btn := button) -> void:
			btn.scale = Vector2.ONE)
		_node_buttons[node_name] = button

func _configure_scene_hud() -> void:
	if _money_panel != null:
		_money_panel.visible = not embedded
		_money_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _money_label != null:
		_money_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _back_button != null:
		_back_button.visible = not view_only and not embedded
		_back_button.disabled = view_only or embedded
		_back_button.focus_mode = Control.FOCUS_NONE
		_back_button.mouse_entered.connect(func() -> void:
			if not _back_button.disabled:
				_back_button.modulate = Color(1.08, 1.08, 1.08))
		_back_button.mouse_exited.connect(func() -> void:
			_back_button.modulate = Color.WHITE if not _back_button.disabled else Color(0.62, 0.62, 0.62, 0.82))
		_back_button.pressed.connect(func() -> void:
			Sfx.play("click")
			get_tree().change_scene_to_file("res://scenes/ui/garage.tscn"))

func _build_embedded_background() -> void:
	var bg := ColorRect.new()
	bg.name = "EmbeddedBackground"
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_STOP
	bg.color = Color(0.05, 0.08, 0.06, 0.88)
	add_child(bg)
	move_child(bg, 0)

func _build_view_controls() -> void:
	for node_name in _node_buttons:
		var button := _node_buttons[node_name] as TextureButton
		if button != null:
			button.disabled = true
	var close := Button.new()
	close.name = "CloseMapButton"
	close.text = "Вернуться"
	close.add_theme_font_size_override("font_size", 22)
	close.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	close.offset_left = -190.0
	close.offset_top = 18.0
	close.offset_right = -20.0
	close.offset_bottom = 64.0
	close.process_mode = Node.PROCESS_MODE_ALWAYS
	close.pressed.connect(func() -> void:
		Sfx.play("click")
		if embedded:
			close_requested.emit()
		else:
			GameState.map_view_only = false
			get_tree().change_scene_to_file("res://scenes/gameplay/drive.tscn"))
	add_child(close)

func _refresh_money() -> void:
	if _money_label != null:
		_money_label.text = "%d" % int(round(GameState.money))

func _refresh_nodes() -> void:
	var current := GameState.current_node
	var neighbors := _neighbors(current)
	for node_name in _node_buttons:
		var button := _node_buttons[node_name] as TextureButton
		if button == null:
			continue
		button.disabled = view_only
		if node_name == current:
			button.modulate = Color(1.2, 1.15, 0.55)
		elif node_name in neighbors:
			button.modulate = Color.WHITE
		else:
			button.modulate = Color(0.45, 0.45, 0.45, 0.82)

func _on_node_pressed(node_name: String) -> void:
	if view_only:
		return
	Sfx.play("click")
	var current := GameState.current_node
	if node_name == current:
		if bool(NODES[node_name].get("fuel", false)):
			get_tree().change_scene_to_file("res://scenes/gameplay/refuel.tscn")
			return
		_open_node_dialog(node_name)
		return
	var edge := _edge_between(current, node_name)
	if edge.is_empty():
		return
	_start_route(node_name, edge)

func _start_route(to_node: String, edge: Dictionary) -> void:
	GameState.route_from = GameState.current_node
	GameState.route_name = to_node
	GameState.route_length = float(edge.get("length", 5000.0))
	GameState.route_hilly = bool(edge.get("hilly", false))
	GameState.route_surface = str(edge.get("surface", "asphalt"))
	get_tree().change_scene_to_file("res://scenes/gameplay/drive.tscn")

func _neighbors(node_name: String) -> Array:
	var out := []
	for edge in EDGES:
		if edge["a"] == node_name:
			out.append(edge["b"])
		elif edge["b"] == node_name:
			out.append(edge["a"])
	return out

func _edge_between(a: String, b: String) -> Dictionary:
	for edge in EDGES:
		if (edge["a"] == a and edge["b"] == b) or (edge["a"] == b and edge["b"] == a):
			return edge
	return {}

func _configure_node_panels() -> void:
	for node_name in NODE_PANELS:
		var config: Dictionary = NODE_PANELS[node_name]
		var panel := get_node_or_null(str(config["path"])) as TextureRect
		if panel == null:
			push_warning("map.gd: не найдена информационная панель точки «%s»" % node_name)
			continue
		panel.visible = false
		_node_panels[node_name] = panel
		var close_button := panel.get_node_or_null("Header/CloseButton") as TextureButton
		if close_button != null:
			close_button.focus_mode = Control.FOCUS_NONE
			close_button.pressed.connect(func() -> void:
				Sfx.play("click")
				_close_node_dialog())
		var load_button := _panel_button(panel, str(config.get("load_button", "")))
		if load_button != null:
			load_button.focus_mode = Control.FOCUS_NONE
			load_button.pressed.connect(_on_load_pressed)
		var unload_button := _panel_button(panel, str(config.get("unload_button", "")))
		if unload_button != null:
			unload_button.focus_mode = Control.FOCUS_NONE
			unload_button.pressed.connect(_on_unload_pressed)

func _panel_button(panel: Control, path: String) -> TextureButton:
	if panel == null or path == "":
		return null
	return panel.get_node_or_null(path) as TextureButton

func _action_button(node: String, action: String) -> TextureButton:
	if not _node_panels.has(node) or not NODE_PANELS.has(node):
		return null
	var config: Dictionary = NODE_PANELS[node]
	return _panel_button(_node_panels[node] as Control, str(config.get(action, "")))

func _node_has_deliverable(node: String) -> bool:
	if not NODES.has(node):
		return false
	for commodity in NODES[node].get("demands", []):
		if GameState.cargo_tons_of(str(commodity)) > 0.0:
			return true
	return false

func _close_node_dialog() -> void:
	_panel_node = ""
	for panel_value in _node_panels.values():
		var panel := panel_value as Control
		if panel != null:
			panel.visible = false

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and (event as InputEventKey).echo:
		return
	if not event.is_action_pressed("back_close"):
		return
	Sfx.play("click")
	if _panel_node != "":
		_close_node_dialog()
	elif view_only:
		if embedded:
			close_requested.emit()
		else:
			GameState.map_view_only = false
			get_tree().change_scene_to_file("res://scenes/gameplay/drive.tscn")
	else:
		get_tree().change_scene_to_file("res://scenes/ui/garage.tscn")
	get_viewport().set_input_as_handled()

func _open_node_dialog(node: String) -> void:
	if not NODES.has(node) or not _node_panels.has(node):
		return
	_close_node_dialog()
	_panel_node = node
	var data: Dictionary = NODES[node]
	var panel := _node_panels[node] as TextureRect
	_fill_panel_labels(panel, node, data)
	_refresh_panel_actions(node, data)
	panel.visible = true
	panel.move_to_front()

func _fill_panel_labels(panel: Control, node: String, data: Dictionary) -> void:
	_set_panel_label(panel, "Header/NodeTitle", node)
	if data.has("produces"):
		_set_panel_label(panel, "Details/ProductionSection/TitleMask/Title", "Производство")
		_set_panel_label(panel, "Details/ProductionSection/TitleMask/Value", _production_text(node, data))
	elif not data.get("demands", []).is_empty():
		_set_panel_label(panel, "Details/ProductionSection/TitleMask/Title", "Принимает")
		_set_panel_label(panel, "Details/ProductionSection/TitleMask/Value", _acceptance_text(data))
	_set_panel_label(panel, "Details/AcceptanceSection/TitleMask/Value", _acceptance_text(data))
	_set_panel_label(panel, "Details/RecipeSection/TitleMask/Value", _recipe_text(data))
	_set_panel_label(panel, "Details/WarehouseSection/TitleMask/Value", _warehouse_text(node, data))

func _set_panel_label(panel: Control, path: String, value: String) -> void:
	var label := panel.get_node_or_null(path) as Label
	if label != null:
		label.text = value

func _production_text(node: String, data: Dictionary) -> String:
	if not data.has("produces"):
		if data.get("fuel", false):
			return "Топливо и обслуживание"
		if data.get("garage", false):
			return "Гараж и рынок города"
		return "Нет производства"
	var commodity := str(data["produces"])
	if _is_product(data, commodity):
		return "%s (на складе — %s)" % [
			_map_commodity_name(commodity),
			_format_map_tons(GameState.node_stock_tons(node, commodity)),
		]
	return "%s (на складе — ∞)" % _map_commodity_name(commodity)

func _acceptance_text(data: Dictionary) -> String:
	var lines := PackedStringArray()
	var prices: Dictionary = data.get("price_per_ton", {})
	for commodity_value in data.get("demands", []):
		var commodity := str(commodity_value)
		lines.append("%s — %s ₽/т" % [
			_map_commodity_name(commodity),
			_format_price(float(prices.get(commodity, 0.0))),
		])
	return "\n".join(lines) if not lines.is_empty() else "Ничего не принимает"

func _recipe_text(data: Dictionary) -> String:
	if not data.has("recipe"):
		return "Нет рецепта переработки"
	var recipe: Dictionary = data["recipe"]
	var inputs: Dictionary = recipe.get("inputs", {})
	var parts := PackedStringArray()
	for commodity in inputs:
		parts.append("%s %s" % [
			_format_map_tons(float(inputs[commodity])),
			_map_commodity_name(str(commodity)),
		])
	return "%s→ %s %s" % [
		" + ".join(parts),
		_format_map_tons(float(recipe.get("output_tons", 0.0))),
		_map_commodity_name(str(recipe.get("output", ""))),
	]

func _warehouse_text(node: String, data: Dictionary) -> String:
	var relevant := {}
	for commodity in data.get("demands", []):
		relevant[str(commodity)] = true
	if data.has("produces") and _is_product(data, str(data["produces"])):
		relevant[str(data["produces"])] = true
	if data.has("recipe"):
		var recipe: Dictionary = data["recipe"]
		for commodity in (recipe.get("inputs", {}) as Dictionary):
			relevant[str(commodity)] = true
	var ids: Array = relevant.keys()
	ids.sort()
	var lines := PackedStringArray()
	for commodity in ids:
		if Commodities.has(str(commodity)):
			lines.append("%s — %s" % [
				_map_commodity_name(str(commodity)),
				_format_map_tons(GameState.node_stock_tons(node, str(commodity))),
			])
	return "\n".join(lines) if not lines.is_empty() else "Склад не используется"

func _refresh_panel_actions(node: String, data: Dictionary) -> void:
	var load_button := _action_button(node, "load_button")
	if load_button != null:
		var can_load := false
		if data.has("produces"):
			var commodity := str(data["produces"])
			can_load = not _is_product(data, commodity) \
				or GameState.node_stock_tons(node, commodity) > 0.0
		_set_texture_button_enabled(load_button, can_load)
		load_button.tooltip_text = "Загрузить товар точки" if can_load else "На складе нет готового товара"
	var unload_button := _action_button(node, "unload_button")
	if unload_button != null:
		var can_unload := _node_has_deliverable(node)
		_set_texture_button_enabled(unload_button, can_unload)
		unload_button.tooltip_text = _unload_tooltip(data) if can_unload else "В кузове нет требуемого товара"

func _set_texture_button_enabled(button: TextureButton, enabled: bool) -> void:
	button.disabled = not enabled
	button.modulate = Color.WHITE if enabled else Color(0.45, 0.45, 0.45, 0.82)

func _unload_tooltip(data: Dictionary) -> String:
	var parts := PackedStringArray()
	var revenue := 0.0
	var prices: Dictionary = data.get("price_per_ton", {})
	for commodity_value in data.get("demands", []):
		var commodity := str(commodity_value)
		var tons := GameState.cargo_tons_of(commodity)
		if tons <= 0.0:
			continue
		parts.append("%s — %s" % [Commodities.name_of(commodity), Commodities.format_tons(tons)])
		revenue += tons * float(prices.get(commodity, 0.0))
	return "Отгрузить %s (+%d ₽)" % [", ".join(parts), int(round(revenue))]

func _on_load_pressed() -> void:
	if not NODES.has(_panel_node):
		return
	var data: Dictionary = NODES[_panel_node]
	if not data.has("produces"):
		return
	var commodity := str(data["produces"])
	var product := _is_product(data, commodity)
	var available := GameState.node_stock_tons(_panel_node, commodity) if product else -1.0
	if product and available <= 0.0:
		_refresh_panel_actions(_panel_node, data)
		return
	Sfx.play("click")
	GameState.load_commodity = commodity
	GameState.load_cap = available
	GameState.load_node = _panel_node
	get_tree().change_scene_to_file("res://scenes/gameplay/load.tscn")

func _on_unload_pressed() -> void:
	if not NODES.has(_panel_node):
		return
	var data: Dictionary = NODES[_panel_node]
	var prices: Dictionary = data.get("price_per_ton", {})
	var unloaded := false
	for commodity_value in data.get("demands", []):
		var commodity := str(commodity_value)
		var tons := GameState.cargo_tons_of(commodity)
		if tons <= 0.0:
			continue
		GameState.deliver_to_node(
			_panel_node,
			commodity,
			tons,
			float(prices.get(commodity, 0.0)),
			data.get("recipe", {})
		)
		unloaded = true
	if unloaded:
		Sfx.play("click")
		_refresh_money()
		_open_node_dialog(_panel_node)

func _is_product(data: Dictionary, commodity: String) -> bool:
	return data.has("recipe") and str((data["recipe"] as Dictionary).get("output", "")) == commodity

func _format_price(price: float) -> String:
	if is_equal_approx(price, round(price)):
		return "%d" % int(round(price))
	return "%.2f" % price

func _format_map_tons(tons: float) -> String:
	return Commodities.format_tons(tons).replace(" т", "т")

func _map_commodity_name(commodity: String) -> String:
	if commodity == "iron_ore":
		return "Жел. руда"
	return Commodities.name_of(commodity)
