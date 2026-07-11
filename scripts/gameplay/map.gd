extends Control
## Сценовая карта на пять точек. Клик по текущей точке открывает действия точки,
## клик по соседней точке запускает маршрут. Дальние точки требуют переезда через город.

signal close_requested

var view_only := false
var embedded := false

const DEFAULT_NODE := "Город"
const MAP_DESIGN_SIZE := Vector2(1152.0, 648.0)
const TEX_TO_LOAD := preload("res://sprites/ui/common/to_load_button.png")
const TEX_CLOSE := preload("res://sprites/ui/common/close_button.png")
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
		"price": {"steel": 280},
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
		"price": {"coal": 6, "iron_ore": 9},
		"recipe": {"inputs": {"coal": 10, "iron_ore": 6}, "output": "steel"},
		"produces": "steel",
	},
}

const EDGES := [
	{ "a": "Город", "b": "Заправка", "length": 6000.0, "surface": "asphalt" },
	{ "a": "Город", "b": "Железная шахта", "length": 8000.0, "hilly": true, "surface": "mud" },
	{ "a": "Город", "b": "Угольная шахта", "length": 11000.0, "surface": "mud" },
	{ "a": "Город", "b": "Металлургический завод", "length": 9000.0, "surface": "asphalt" },
	{ "a": "Заправка", "b": "Железная шахта", "length": 5000.0, "surface": "mud" },
]

@onready var _map_content: Control = get_node_or_null("MapContent") as Control
@onready var _money_panel: TextureRect = get_node_or_null("MoneyPanel") as TextureRect
@onready var _money_label: Label = get_node_or_null("MoneyPanel/MoneyLabel") as Label
@onready var _back_button: TextureButton = get_node_or_null("BackButton") as TextureButton

var _node_buttons: Dictionary = {}
var _node_panel: Control = null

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
	_configure_safe_area()
	_refresh_money()
	_refresh_nodes()

	if view_only:
		_build_view_controls()
	elif _node_demands(GameState.current_node, GameState.cargo_kind) and GameState.cargo_count > 0:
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

func _configure_safe_area() -> void:
	SafeArea.track(_back_button, SafeArea.LEFT | SafeArea.BOTTOM, 8.0)
	SafeArea.track(_money_panel, SafeArea.RIGHT | SafeArea.TOP, 8.0)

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
	close.position = Vector2(get_viewport_rect().size.x - 190.0, 18.0)
	close.size = Vector2(170.0, 46.0)
	close.process_mode = Node.PROCESS_MODE_ALWAYS
	close.pressed.connect(func() -> void:
		Sfx.play("click")
		if embedded:
			close_requested.emit()
		else:
			GameState.map_view_only = false
			get_tree().change_scene_to_file("res://scenes/gameplay/drive.tscn"))
	add_child(close)
	SafeArea.track(close, SafeArea.RIGHT | SafeArea.TOP, 8.0)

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

func _node_demands(node: String, commodity: String) -> bool:
	if commodity == "" or not NODES.has(node):
		return false
	return commodity in NODES[node].get("demands", [])

func _close_node_dialog() -> void:
	if _node_panel != null:
		_node_panel.queue_free()
		_node_panel = null

func _open_node_dialog(node: String) -> void:
	_close_node_dialog()
	if not NODES.has(node):
		return
	var data: Dictionary = NODES[node]
	var viewport_size := get_viewport_rect().size

	_node_panel = Control.new()
	_node_panel.name = "NodeActionPanel"
	_node_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_node_panel)

	var dim := ColorRect.new()
	dim.name = "NodeActionDimmer"
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.color = Color(0, 0, 0, 0.55)
	_node_panel.add_child(dim)

	var box := Panel.new()
	box.name = "NodeActionBox"
	box.position = Vector2(viewport_size.x * 0.5 - 280.0, viewport_size.y * 0.5 - 240.0)
	box.size = Vector2(560.0, 480.0)
	_node_panel.add_child(box)

	var title := Label.new()
	title.name = "NodeActionTitle"
	title.text = "%s  (вы здесь)" % node
	title.position = Vector2(20.0, 16.0)
	title.size = Vector2(520.0, 36.0)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 26)
	box.add_child(title)

	var y := 64.0
	if data.has("produces"):
		var prod_id := str(data["produces"])
		var prod_line := "Производит: %s" % Commodities.name_of(prod_id)
		if _is_product(data, prod_id):
			prod_line += "  (на складе: %d)" % GameState.node_stock_of(node, prod_id)
		_panel_label(box, prod_line, y)
		y += 30.0
	for demand in data.get("demands", []):
		var commodity := str(demand)
		var price := int((data.get("price", {}) as Dictionary).get(commodity, 0))
		_panel_label(box, "Принимает: %s - %d за шт." % [Commodities.name_of(commodity), price], y)
		y += 30.0
	if data.has("recipe"):
		var recipe: Dictionary = data["recipe"]
		var inputs: Dictionary = recipe["inputs"]
		var parts := PackedStringArray()
		var stock := PackedStringArray()
		for ingredient in inputs:
			var id := str(ingredient)
			parts.append("%d %s" % [int(inputs[ingredient]), Commodities.name_of(id)])
			stock.append("%s %d/%d" % [Commodities.name_of(id), GameState.node_stock_of(node, id), int(inputs[ingredient])])
		_panel_label(box, "Рецепт: %s -> 1 %s" % [" + ".join(parts), Commodities.name_of(str(recipe["output"]))], y)
		y += 30.0
		_panel_label(box, "Склад: %s" % ", ".join(stock), y)
		y += 30.0
	if data.get("fuel", false):
		_panel_label(box, "Можно заправиться.", y)
		y += 30.0
	if data.get("garage", false):
		_panel_label(box, "Гараж доступен из города.", y)
		y += 30.0

	var ay := 276.0
	if data.has("produces"):
		var load_id := str(data["produces"])
		var product := _is_product(data, load_id)
		var available := GameState.node_stock_of(node, load_id) if product else -1
		var load_btn := _panel_texture_button(box, TEX_TO_LOAD, ay)
		ay += 56.0
		load_btn.disabled = product and available <= 0
		load_btn.pressed.connect(func() -> void:
			Sfx.play("click")
			GameState.load_commodity = load_id
			GameState.load_cap = available if product else -1
			GameState.load_node = node
			get_tree().change_scene_to_file("res://scenes/gameplay/load.tscn"))
	if _node_demands(node, GameState.cargo_kind) and GameState.cargo_count > 0:
		var sell_id := GameState.cargo_kind
		var sell_price := int((data.get("price", {}) as Dictionary).get(sell_id, 0))
		var sell_count := GameState.cargo_count
		var sell_btn := _panel_button(box, "Отгрузить: %s x%d  +%d" % [Commodities.name_of(sell_id), sell_count, sell_count * sell_price], ay)
		ay += 56.0
		sell_btn.pressed.connect(func() -> void:
			Sfx.play("click")
			GameState.deliver_to_node(node, sell_id, sell_count, sell_price, data.get("recipe", {}))
			_refresh_money()
			_open_node_dialog(node))
	if data.get("fuel", false):
		var fuel_btn := _panel_button(box, "Заправиться", ay)
		ay += 56.0
		fuel_btn.pressed.connect(func() -> void:
			Sfx.play("click")
			get_tree().change_scene_to_file("res://scenes/gameplay/refuel.tscn"))
	if data.get("garage", false):
		var garage_btn := _panel_button(box, "В гараж", ay)
		ay += 56.0
		garage_btn.pressed.connect(func() -> void:
			Sfx.play("click")
			get_tree().change_scene_to_file("res://scenes/ui/garage.tscn"))

	var close := TextureButton.new()
	close.name = "CloseNodeActionButton"
	close.texture_normal = TEX_CLOSE
	close.ignore_texture_size = true
	close.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
	close.focus_mode = Control.FOCUS_NONE
	close.position = Vector2(178.0, 410.0)
	close.size = Vector2(204.0, 59.0)
	close.pressed.connect(func() -> void:
		Sfx.play("click")
		_close_node_dialog())
	box.add_child(close)

func _is_product(data: Dictionary, commodity: String) -> bool:
	return data.has("recipe") and str((data["recipe"] as Dictionary).get("output", "")) == commodity

func _panel_label(box: Panel, text: String, y: float, color := Color(1, 1, 1)) -> void:
	var label := Label.new()
	label.text = text
	label.position = Vector2(24.0, y)
	label.size = Vector2(512.0, 28.0)
	label.add_theme_font_size_override("font_size", 20)
	label.add_theme_color_override("font_color", color)
	box.add_child(label)

func _panel_button(box: Panel, text: String, y: float) -> Button:
	var button := Button.new()
	button.text = text
	button.add_theme_font_size_override("font_size", 20)
	button.position = Vector2(120.0, y)
	button.size = Vector2(320.0, 46.0)
	box.add_child(button)
	return button

func _panel_texture_button(box: Panel, texture: Texture2D, y: float) -> TextureButton:
	var button := TextureButton.new()
	button.texture_normal = texture
	button.ignore_texture_size = true
	button.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
	button.focus_mode = Control.FOCUS_NONE
	button.position = Vector2(178.0, y)
	button.size = Vector2(204.0, 59.0)
	box.add_child(button)
	return button
