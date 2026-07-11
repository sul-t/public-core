extends Node2D
## Сцена погрузки сыпучего груза: короткая ровная дорога. Игрок выезжает из домика-выезда (x≈0),
## подъезжает кузовом под бункер-течку (CHUTE_X), удержанием кнопки «Грузить (держи)»
## сыплет в кузов уголь или железную руду, возвращается к домику и выходит на карту. current_node
## остаётся точкой погрузки. Загруженное число кусков уходит в GameState.cargo_kind/cargo_count и
## грузится в поездке (см. drive.gd). По образцу refuel.gd (домик/возврат/удержание кнопки).

@onready var truck: RigidBody2D = $Truck
@onready var hud: CanvasLayer = $HUD

const GROUND_Y := 120.0
const ROAD_START := -260.0
const ROAD_END := 1800.0
const CHUTE_X := 1400.0       # позиция течки бункера
const CHUTE_MOUTH_Y := -34.0  # высота, с которой сыплется уголь (над дорогой)
const LOAD_ZONE_MARGIN := 56.0 # запас по краям кузова/прицепа для включения погрузки
const HUT_NEAR := 130.0       # «у домика» — порог появления окна возврата
const LEFT_MARK := 380.0      # отъехал достаточно далеко (чтобы окно не всплыло на старте)
## Интервал между падающими кусками угля при удержании (с).
const POUR_INTERVAL := 0.12
const TEX_BULK_LOADER := preload("res://sprites/environment/bulk_loader.png")
const LOAD_BUTTON_TEXTURES := {
	"coal": preload("res://sprites/ui/load/load_coal_button.png"),
	"iron_ore": preload("res://sprites/ui/load/load_iron_ore_button.png"),
	"steel": preload("res://sprites/ui/load/load_steel_button.png"),
}

var _load_btn: TextureButton = null
var _status: Label = null
var _meter_fill: ColorRect = null
var _meter_label: Label = null
var _return_panel: Control = null
var _return_info: Label = null
var _controls: DriveControls = null
var _truck_cargo: Cargo = null
var _trailer_cargo: Cargo = null
var _trailer: Trailer = null
var _load_held := false

var _has_bed := false
var _capacity := 0           # ориентир для шкалы (лимит склада, либо вместимость кузова)
var _truck_bay: Dictionary = {}
var _trailer_bay: Dictionary = {}
var _active_target := "truck"
var _locked_target := ""
var _left_start := false
var _pour_cd := 0.0

## Что грузим и откуда (заданы на карте в диалоге точки, см. GameState.load_*).
var _commodity := "coal"
var _cap := -1               # жёсткий лимит кусков (-1 = без лимита, как сырьевой источник)
var _src_node := ""

func _ready() -> void:
	GameState.ensure_fuel()
	GameState.fuel = maxf(GameState.fuel, 4.0)  # резерв, чтобы доехать до течки

	_commodity = GameState.load_commodity if Commodities.has(GameState.load_commodity) else "coal"
	_cap = GameState.load_cap
	_src_node = GameState.load_node

	truck.limit_min_x = 0.0
	truck.limit_max_x = ROAD_END

	_build_ground()
	_build_hut()
	_build_chute()
	_setup_trailer()
	_setup_cargo()
	_build_hud()

	# Панель управления + приборы (приборка теперь внутри неё). drive_only=false — без
	# расстояния/паузы (на погрузке они не нужны; для манёвра под течкой — режим R).
	var ctrl_scene: PackedScene = load("res://scenes/ui/drive_controls.tscn")
	_controls = ctrl_scene.instantiate() as DriveControls
	hud.add_child(_controls)
	_controls.setup(truck, false)
	# Экшен погрузки должен быть выше полноэкранного HUD управления.
	hud.move_child(_load_btn, hud.get_child_count() - 1)
	hud.move_child(_status, hud.get_child_count() - 1)
	hud.move_child(_return_panel, hud.get_child_count() - 1)

	Sfx.bind_truck(truck)  # озвучка хода под течкой

func _exit_tree() -> void:
	_load_held = false
	Sfx.bind_truck(null)

func _setup_trailer() -> void:
	_trailer = TrailerFactory.attach(self, truck, GameState.selected_truck, GameState.selected_trailer)

## Сыпучий груз грузим в тот открытый отсек, который стоит под течкой: кузов или прицеп.
func _setup_cargo() -> void:
	var truck_id: String = GameState.selected_truck
	_truck_bay = VehicleDB.get_bay(truck_id)
	if not _truck_bay.is_empty():
		_truck_cargo = _create_cargo_target("TruckCargo", truck, _truck_bay)

	var trailer_id := _trailer.trailer_id if _trailer != null else ""
	_trailer_bay = VehicleDB.get_trailer_bay(trailer_id)
	if _trailer != null and not _trailer_bay.is_empty():
		_trailer_cargo = _create_cargo_target("TrailerCargo", _trailer, _trailer_bay)

	_has_bed = _truck_cargo != null or _trailer_cargo != null
	_active_target = "trailer" if _trailer_cargo != null else "truck"
	_capacity = _capacity_for_target(_active_target)

func _create_cargo_target(node_name: String, body: RigidBody2D, bay: Dictionary) -> Cargo:
	var cargo_node := Cargo.new()
	cargo_node.name = node_name
	add_child(cargo_node)
	cargo_node.begin_pour_on_body(body, bay, _commodity)
	return cargo_node

## Запас земли за пределами движения (как GROUND_PAD в drive.gd): иначе правый предел
## (limit_max_x == ROAD_END) совпадал бы с краем земли и передок грузовика свешивался бы
## за обрыв на границе — машина клевала носом и проваливалась сквозь текстуру.
const GROUND_PAD := 300.0

## Ровная земля (StaticBody2D) на всю сцену — грузовик едет по ней.
func _build_ground() -> void:
	var ground := StaticBody2D.new()
	ground.name = "Ground"
	var lo := ROAD_START - GROUND_PAD
	var hi := ROAD_END + GROUND_PAD
	var poly := PackedVector2Array([
		Vector2(lo, GROUND_Y), Vector2(hi, GROUND_Y),
		Vector2(hi, 2000.0), Vector2(lo, 2000.0)])
	var col := CollisionPolygon2D.new()
	col.polygon = poly
	ground.add_child(col)
	add_child(ground)
	move_child(ground, truck.get_index())

func _poly(parent: Node2D, pts: PackedVector2Array, color: Color) -> void:
	var p := Polygon2D.new()
	p.polygon = pts
	p.color = color
	parent.add_child(p)

## Домик-выезд у старта (x≈0): откуда выезжаем и куда возвращаемся.
func _build_hut() -> void:
	var hut := Node2D.new()
	hut.position = Vector2(-60.0, 0.0)
	add_child(hut)
	_poly(hut, PackedVector2Array([Vector2(-200, 120), Vector2(-40, 120), Vector2(-40, -30), Vector2(-200, -30)]), Color(0.6, 0.5, 0.42))
	_poly(hut, PackedVector2Array([Vector2(-215, -30), Vector2(-25, -30), Vector2(-120, -85)]), Color(0.45, 0.36, 0.3))
	_poly(hut, PackedVector2Array([Vector2(-150, 120), Vector2(-70, 120), Vector2(-70, 20), Vector2(-150, 20)]), Color(0.2, 0.2, 0.23))
	var sign := Label.new()
	sign.text = "Выезд"
	sign.position = Vector2(-210, -128)
	sign.add_theme_font_size_override("font_size", 22)
	sign.add_theme_color_override("font_color", Color(1, 1, 1))
	sign.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	sign.add_theme_constant_override("outline_size", 5)
	hut.add_child(sign)

## Бункер-течка угля над дорогой у CHUTE_X: высокий короб на опорах, сужающийся к течке.
func _build_chute() -> void:
	var chute := Node2D.new()
	chute.position = Vector2(CHUTE_X, 0.0)
	add_child(chute)
	move_child(chute, truck.get_index())  # за грузовиком по слою (уголь сыплется перед кузовом)
	var loader := Sprite2D.new()
	loader.name = "BulkLoaderSprite"
	loader.texture = TEX_BULK_LOADER
	loader.position = Vector2(0.0, -81.0)
	loader.scale = Vector2(0.42, 0.42)
	chute.add_child(loader)
	# Небольшая цветная вставка в сопле показывает выбранный товар, но сам механизм
	# остаётся универсальным для угля, железной руды и продукта печи.
	var fill := Polygon2D.new()
	fill.name = "CommodityInNozzle"
	fill.polygon = PackedVector2Array([
		Vector2(-29, -48), Vector2(29, -48),
		Vector2(23, CHUTE_MOUTH_Y), Vector2(-23, CHUTE_MOUTH_Y),
	])
	fill.color = Commodities.color_of(_commodity)
	chute.add_child(fill)

func _build_hud() -> void:
	var hint := Label.new()
	var cn := Commodities.name_of(_commodity)
	if _has_bed:
		hint.text = "Подведи кузов под течку «%s» и держи «Грузить», затем вернись к домику «Выезд»" % cn
	else:
		hint.text = "Этой машине нужен кузов — «%s» грузить некуда. Вернись к домику «Выезд»" % cn
	hint.position = Vector2(20, 16)
	hint.size = Vector2(get_viewport().get_visible_rect().size.x - 40.0, 28.0)
	hint.add_theme_font_size_override("font_size", 20)
	hint.add_theme_color_override("font_color", Color(1, 1, 1))
	hint.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	hint.add_theme_constant_override("outline_size", 5)
	hud.add_child(hint)
	SafeArea.track(hint, SafeArea.LEFT | SafeArea.RIGHT | SafeArea.TOP, 8.0)

	# Шкала «Загружено».
	var bg := ColorRect.new()
	bg.position = Vector2(20, 52)
	bg.size = Vector2(240, 24)
	bg.color = Color(0, 0, 0, 0.55)
	hud.add_child(bg)
	SafeArea.track(bg, SafeArea.LEFT | SafeArea.TOP, 8.0)
	_meter_fill = ColorRect.new()
	_meter_fill.position = Vector2(22, 54)
	_meter_fill.size = Vector2(0, 20)
	_meter_fill.color = Color(0.55, 0.55, 0.6)
	hud.add_child(_meter_fill)
	SafeArea.track(_meter_fill, SafeArea.LEFT | SafeArea.TOP, 8.0)
	_meter_label = Label.new()
	_meter_label.position = Vector2(26, 51)
	_meter_label.add_theme_font_size_override("font_size", 16)
	_meter_label.add_theme_color_override("font_color", Color(1, 1, 1))
	_meter_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_meter_label.add_theme_constant_override("outline_size", 4)
	hud.add_child(_meter_label)
	SafeArea.track(_meter_label, SafeArea.LEFT | SafeArea.TOP, 8.0)

	# Кнопка погрузки (видна под течкой на остановке). Сыплет, ПОКА удерживается.
	var vp := get_viewport().get_visible_rect().size
	_load_btn = TextureButton.new()
	_load_btn.texture_normal = LOAD_BUTTON_TEXTURES.get(_commodity, LOAD_BUTTON_TEXTURES["coal"])
	_load_btn.ignore_texture_size = true
	_load_btn.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
	_load_btn.size = Vector2(260, 62)
	_load_btn.position = Vector2((vp.x - _load_btn.size.x) * 0.5, vp.y * 0.4)
	_load_btn.focus_mode = Control.FOCUS_NONE
	_load_btn.visible = false
	_load_btn.button_down.connect(func() -> void: _load_held = true)
	_load_btn.button_up.connect(func() -> void: _load_held = false)
	hud.add_child(_load_btn)

	# Статус погрузки.
	_status = Label.new()
	_status.position = Vector2(vp.x * 0.5 - 160, vp.y * 0.4 - 44)
	_status.size = Vector2(320, 30)
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.add_theme_font_size_override("font_size", 22)
	_status.add_theme_color_override("font_color", Color(1, 1, 1))
	_status.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_status.add_theme_constant_override("outline_size", 5)
	_status.visible = false
	hud.add_child(_status)

	# Окно возврата на карту (у домика после погрузки).
	_return_panel = Control.new()
	_return_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_return_panel.visible = false
	hud.add_child(_return_panel)
	var dim := ColorRect.new()
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.color = Color(0, 0, 0, 0.5)
	_return_panel.add_child(dim)
	var box := Panel.new()
	box.position = Vector2(vp.x * 0.5 - 220, vp.y * 0.5 - 90)
	box.size = Vector2(440, 180)
	_return_panel.add_child(box)
	_return_info = Label.new()
	_return_info.position = Vector2(20, 28)
	_return_info.size = Vector2(400, 40)
	_return_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_return_info.add_theme_font_size_override("font_size", 26)
	box.add_child(_return_info)
	var ret := Button.new()
	ret.text = "Вернуться на карту"
	ret.add_theme_font_size_override("font_size", 22)
	ret.position = Vector2(70, 100)
	ret.size = Vector2(300, 52)
	ret.pressed.connect(_on_return)
	box.add_child(ret)

func _target_under_chute(body: RigidBody2D, bay: Dictionary) -> bool:
	if body == null or bay.is_empty():
		return false
	var local := body.to_local(Vector2(CHUTE_X, CHUTE_MOUTH_Y))
	return local.x >= float(bay["x_min"]) - LOAD_ZONE_MARGIN \
		and local.x <= float(bay["x_max"]) + LOAD_ZONE_MARGIN

func _target_distance(body: RigidBody2D, bay: Dictionary) -> float:
	if body == null or bay.is_empty():
		return INF
	var local := body.to_local(Vector2(CHUTE_X, CHUTE_MOUTH_Y))
	var center := (float(bay["x_min"]) + float(bay["x_max"])) * 0.5
	return absf(local.x - center)

func _choose_load_target() -> String:
	if _locked_target != "":
		return _locked_target if _target_under_chute(_body_for_target(_locked_target), _bay_for_target(_locked_target)) else ""
	var truck_ok := _target_under_chute(truck, _truck_bay)
	var trailer_ok := _target_under_chute(_trailer, _trailer_bay)
	if truck_ok and trailer_ok:
		return "trailer" if _target_distance(_trailer, _trailer_bay) < _target_distance(truck, _truck_bay) else "truck"
	if trailer_ok:
		return "trailer"
	if truck_ok:
		return "truck"
	return ""

func _body_for_target(target: String) -> RigidBody2D:
	if target == "trailer":
		return _trailer
	return truck

func _bay_for_target(target: String) -> Dictionary:
	if target == "trailer":
		return _trailer_bay
	return _truck_bay

func _cargo_for_target(target: String) -> Cargo:
	if target == "trailer":
		return _trailer_cargo
	return _truck_cargo

func _capacity_for_target(target: String) -> int:
	if _cap >= 0:
		return _cap
	if target == "trailer" and _trailer != null:
		return VehicleDB.trailer_coal_capacity(_trailer.trailer_id)
	return VehicleDB.coal_capacity(GameState.selected_truck)

func _loaded_for_target(target: String) -> int:
	var cargo_node := _cargo_for_target(target)
	return cargo_node.crates_in_bed() if cargo_node != null else 0

func _loaded_total() -> int:
	return _loaded_for_target("truck") + _loaded_for_target("trailer")

func _best_loaded_target() -> String:
	if _locked_target != "" and _loaded_for_target(_locked_target) > 0:
		return _locked_target
	var truck_loaded := _loaded_for_target("truck")
	var trailer_loaded := _loaded_for_target("trailer")
	if trailer_loaded > truck_loaded:
		return "trailer"
	if truck_loaded > 0:
		return "truck"
	return "trailer" if trailer_loaded > 0 else ""

func _physics_process(delta: float) -> void:
	var x := truck.global_position.x
	if x > LEFT_MARK:
		_left_start = true

	var target := _choose_load_target()
	if target != "":
		_active_target = target
	var loaded := _loaded_for_target(_active_target)

	# Открытый отсек под течкой: сопло попадает в диапазон кузова/прицепа, машина почти стоит.
	# Лимита по количеству НЕТ — грузим, сколько влезет; лишний уголь просто пересыпается через
	# борта (естественный «потолок» — кузов переполняется и уголь падает на дорогу).
	var aligned := target != ""
	var slow := absf(truck.ground_speed) < 40.0
	# Лимит склада: если задан (_cap >= 0) — больше него не грузим (продукта на складе ограничено).
	var at_cap := _cap >= 0 and _loaded_total() >= _cap
	var can_load := _has_bed and aligned and slow and not at_cap

	_load_btn.visible = can_load
	if not can_load:
		_load_held = false
	# Сыплем товар, ПОКА кнопка реально удерживается.
	if can_load and _load_held:
		if _locked_target == "":
			_locked_target = target
			_active_target = target
		_pour_cd -= delta
		if _pour_cd <= 0.0:
			_pour_cd = POUR_INTERVAL
			_drop_lump(_locked_target)
		_status.visible = true
		_status.text = "Погрузка…"
	elif at_cap and aligned:
		_status.visible = true
		_status.text = "Склад пуст — больше нет"
	elif _has_bed and aligned and not slow:
		_status.visible = true
		_status.text = "Остановись под течкой"
	else:
		_status.visible = false

	_capacity = _capacity_for_target(_active_target)
	_update_meter(loaded)

	# Окно возврата — когда вернулись к домику после выезда.
	var at_hut := x < HUT_NEAR
	if _left_start and at_hut and not _return_panel.visible:
		_return_info.text = "Загружено %s: %d куск." % [Commodities.name_of(_commodity).to_lower(), _loaded_total()]
		_return_panel.visible = true
		_controls.visible = false
	elif _return_panel.visible and not at_hut:
		_return_panel.visible = false
		_controls.visible = true

## Роняет один кусок угля из горловины течки в выбранный открытый отсек.
func _drop_lump(target: String) -> void:
	var cargo_node := _cargo_for_target(target)
	if cargo_node == null:
		return
	var wx := CHUTE_X + randf_range(-10.0, 10.0)
	cargo_node.spawn_lump(Vector2(wx, CHUTE_MOUTH_Y))
	Sfx.play("pour")  # стук падающего угля

func _update_meter(loaded: int) -> void:
	# Лимита нет: полоса заполняется к «полному кузову» (_capacity) как ориентир и упирается,
	# но грузить можно и дальше — счётчик растёт.
	var frac := clampf(float(loaded) / maxf(float(_capacity), 1.0), 0.0, 1.0)
	_meter_fill.size.x = 236.0 * frac
	_meter_fill.color = Color(0.45, 0.78, 0.45) if frac >= 1.0 else Color(0.55, 0.55, 0.6)
	_meter_label.text = "Загружено: %d куск." % loaded

## Возврат на карту: фиксируем загруженный товар в GameState (грузится в поездке, см. drive.gd).
## Если грузили продукт со склада точки (_src_node) — списываем загруженное с её склада.
func _on_return() -> void:
	var target := _best_loaded_target()
	var loaded := _loaded_for_target(target)
	if loaded > 0:
		GameState.cargo_kind = _commodity
		GameState.cargo_count = loaded
		GameState.cargo_target = target
		if _src_node != "" and GameState.node_stock_of(_src_node, _commodity) > 0:
			GameState._add_node_stock(_src_node, _commodity, -loaded)
	else:
		GameState.clear_cargo()
	Sfx.bind_truck(null)
	GameState.save_game()  # автосейв: загруженный сыпучий груз сохранён
	get_tree().change_scene_to_file("res://scenes/gameplay/map.tscn")
