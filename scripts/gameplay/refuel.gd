extends Node2D
## Сцена заправки: короткая ровная дорога. Игрок выезжает из домика-выезда (x≈0),
## подъезжает к колонке (PUMP_X), по кнопке заправляет бак, возвращается к домику и
## выходит на карту. current_node остаётся «Заправка». Переиспользуем truck.tscn
## (его физика/коробка/камера) и параллакс-фон; землю и здания строим кодом.

@onready var truck: RigidBody2D = $Truck
@onready var hud: CanvasLayer = $HUD

const GROUND_Y := 120.0
const ROAD_START := -260.0
const ROAD_END := 1800.0
const PUMP_X := 1500.0      # позиция топливной колонки
const PUMP_NEAR := 150.0    # на каком расстоянии можно заправляться
const HUT_NEAR := 130.0     # «у домика» — порог появления окна возврата
const LEFT_MARK := 380.0    # отъехал достаточно далеко (чтобы окно не всплыло на старте)

## Сколько секунд на полный бак при удержании кнопки (скорость налива = cap / FILL_TIME).
const FILL_TIME := 2.5

var _fuel_fill: ColorRect = null
var _fuel_label: Label = null
var _money_label: Label = null
var _refuel_btn: Button = null
var _status: Label = null
var _return_panel: Control = null
var _return_info: Label = null
var _controls: DriveControls = null
var _trailer: Trailer = null
var _refuel_held := false
var _refuel_keyboard_active := false

var _left_start := false
var _filling := false

func _ready() -> void:
	GameState.ensure_fuel()
	# Небольшой резерв, чтобы доехать до колонки, даже если приехали с пустым баком.
	GameState.fuel = maxf(GameState.fuel, 4.0)

	truck.limit_min_x = 0.0
	truck.limit_max_x = ROAD_END

	_build_ground()
	_build_hut()
	_build_pump()
	_setup_trailer()
	_build_hud()

	# Экранное управление: селектор передач + педали (для заднего хода у колонки — режим R).
	# Панель управления + приборы (приборка теперь внутри неё). drive_only=false — без
	# расстояния/паузы (на заправке они не нужны).
	var ctrl_scene: PackedScene = load("res://scenes/ui/drive_controls.tscn")
	_controls = ctrl_scene.instantiate() as DriveControls
	hud.add_child(_controls)
	_controls.setup(truck, false)
	hud.move_child(_refuel_btn, hud.get_child_count() - 1)
	hud.move_child(_status, hud.get_child_count() - 1)
	hud.move_child(_return_panel, hud.get_child_count() - 1)

	Sfx.bind_truck(truck)  # озвучка хода у колонки

func _exit_tree() -> void:
	_refuel_held = false
	_refuel_keyboard_active = false
	Sfx.pump(false)
	Sfx.bind_truck(null)

func _setup_trailer() -> void:
	_trailer = TrailerFactory.attach(self, truck, GameState.selected_truck, GameState.selected_trailer)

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

## Топливная колонка у PUMP_X.
func _build_pump() -> void:
	var pump := Node2D.new()
	pump.position = Vector2(PUMP_X, 0.0)
	add_child(pump)
	# Площадка-остров.
	_poly(pump, PackedVector2Array([Vector2(-70, 120), Vector2(70, 120), Vector2(70, 108), Vector2(-70, 108)]), Color(0.45, 0.45, 0.48))
	# Корпус колонки.
	_poly(pump, PackedVector2Array([Vector2(-22, 108), Vector2(22, 108), Vector2(22, 4), Vector2(-22, 4)]), Color(0.85, 0.30, 0.28))
	# Дисплей.
	_poly(pump, PackedVector2Array([Vector2(-14, 22), Vector2(14, 22), Vector2(14, 46), Vector2(-14, 46)]), Color(0.15, 0.18, 0.2))
	# Шланг-колпак сверху.
	_poly(pump, PackedVector2Array([Vector2(-22, 4), Vector2(22, 4), Vector2(22, -8), Vector2(-22, -8)]), Color(0.95, 0.78, 0.2))
	var sign := Label.new()
	sign.text = "Колонка"
	sign.position = Vector2(-50, -54)
	sign.add_theme_font_size_override("font_size", 22)
	sign.add_theme_color_override("font_color", Color(1, 1, 1))
	sign.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	sign.add_theme_constant_override("outline_size", 5)
	pump.add_child(sign)

func _capacity() -> float:
	return float(GameState.effective_truck(GameState.selected_truck).get("fuel_capacity", 60.0))

func _build_hud() -> void:
	# Подсказка сверху.
	var hint := Label.new()
	hint.text = "Подъедь к колонке и заправься, затем вернись к домику «Выезд»"
	hint.set_anchors_preset(Control.PRESET_TOP_WIDE)
	hint.offset_left = 20.0
	hint.offset_top = 16.0
	hint.offset_right = -20.0
	hint.offset_bottom = 70.0
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", 20)
	hint.add_theme_color_override("font_color", Color(1, 1, 1))
	hint.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	hint.add_theme_constant_override("outline_size", 5)
	hud.add_child(hint)

	# Полоса топлива.
	var bg := ColorRect.new()
	bg.position = Vector2(20, 52)
	bg.size = Vector2(240, 24)
	bg.color = Color(0, 0, 0, 0.55)
	hud.add_child(bg)
	_fuel_fill = ColorRect.new()
	_fuel_fill.position = Vector2(22, 54)
	_fuel_fill.size = Vector2(236, 20)
	_fuel_fill.color = Color(0.4, 0.8, 0.4)
	hud.add_child(_fuel_fill)
	_fuel_label = Label.new()
	_fuel_label.position = Vector2(26, 51)
	_fuel_label.add_theme_font_size_override("font_size", 16)
	_fuel_label.add_theme_color_override("font_color", Color(1, 1, 1))
	_fuel_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_fuel_label.add_theme_constant_override("outline_size", 4)
	hud.add_child(_fuel_label)

	# Баланс денег + цена топлива.
	_money_label = Label.new()
	_money_label.position = Vector2(20, 84)
	_money_label.add_theme_font_size_override("font_size", 20)
	_money_label.add_theme_color_override("font_color", Color(1, 0.95, 0.55))
	_money_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_money_label.add_theme_constant_override("outline_size", 5)
	hud.add_child(_money_label)

	# Кнопка заправки (видна у колонки на остановке). Заправляет, ПОКА удерживается.
	_refuel_btn = Button.new()
	_refuel_btn.text = "Заправить (держи)"
	_refuel_btn.add_theme_font_size_override("font_size", 24)
	_refuel_btn.size = Vector2(260, 56)
	# Выше центра — чтобы не лечь на педали (низ) и селектор передач (лево).
	_refuel_btn.set_anchors_preset(Control.PRESET_CENTER)
	_refuel_btn.anchor_top = 0.4
	_refuel_btn.anchor_bottom = 0.4
	_refuel_btn.offset_left = -130.0
	_refuel_btn.offset_top = -28.0
	_refuel_btn.offset_right = 130.0
	_refuel_btn.offset_bottom = 28.0
	_refuel_btn.visible = false
	_refuel_btn.button_down.connect(func() -> void: _refuel_held = true)
	_refuel_btn.button_up.connect(func() -> void: _refuel_held = false)
	hud.add_child(_refuel_btn)

	# Статус заправки.
	_status = Label.new()
	_status.set_anchors_preset(Control.PRESET_CENTER)
	_status.anchor_top = 0.4
	_status.anchor_bottom = 0.4
	_status.offset_left = -120.0
	_status.offset_top = -72.0
	_status.offset_right = 120.0
	_status.offset_bottom = -42.0
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.add_theme_font_size_override("font_size", 22)
	_status.add_theme_color_override("font_color", Color(1, 1, 1))
	_status.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_status.add_theme_constant_override("outline_size", 5)
	_status.visible = false
	hud.add_child(_status)

	# Окно возврата на карту (у домика после поездки к колонке).
	_return_panel = Control.new()
	_return_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_return_panel.visible = false
	hud.add_child(_return_panel)
	var dim := ColorRect.new()
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.color = Color(0, 0, 0, 0.5)
	_return_panel.add_child(dim)
	var box := Panel.new()
	box.set_anchors_preset(Control.PRESET_CENTER)
	box.offset_left = -220.0
	box.offset_top = -90.0
	box.offset_right = 220.0
	box.offset_bottom = 90.0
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
	ret.pressed.connect(_return_to_map)
	box.add_child(ret)

func _return_to_map() -> void:
	Sfx.pump(false)
	Sfx.bind_truck(null)
	GameState.save_game()  # автосейв: топливо долито, деньги списаны
	get_tree().change_scene_to_file("res://scenes/gameplay/map.tscn")

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and (event as InputEventKey).echo:
		return
	if event.is_action_pressed("context_action"):
		if _refuel_keyboard_active or _refuel_btn.visible:
			_refuel_keyboard_active = not _refuel_keyboard_active
			Sfx.play("click")
			get_viewport().set_input_as_handled()
	elif event.is_action_pressed("toggle_map") or event.is_action_pressed("back_close"):
		Sfx.play("click")
		_return_to_map()
		get_viewport().set_input_as_handled()

func _process(_delta: float) -> void:
	_update_fuel_bar()

func _physics_process(delta: float) -> void:
	var x := truck.global_position.x
	if x > LEFT_MARK:
		_left_start = true

	var cap := _capacity()
	var at_pump := absf(x - PUMP_X) < PUMP_NEAR
	var slow := absf(truck.ground_speed) < 40.0
	var full := GameState.fuel >= cap - 0.01
	var broke := GameState.money <= 0.0

	# Кнопка «Заправить» — у колонки, на месте, бак не полон, есть деньги. Видна и во
	# время налива: прятать её на _filling рвало удержание (кнопка теряла нажатость).
	var can_fill := at_pump and slow and not full and not broke
	_refuel_btn.visible = can_fill
	if not can_fill:
		_refuel_held = false
		_refuel_keyboard_active = false
	# Экранную кнопку удерживают, клавиша F переключает заправку первым/повторным нажатием.
	_filling = can_fill and (_refuel_held or _refuel_keyboard_active)
	if _filling:
		# Сколько хотим долить за кадр, ограничено вместимостью бака И деньгами игрока.
		var add := minf(cap / FILL_TIME * delta, cap - GameState.fuel)
		var cost := GameState.fuel_cost(add)
		if cost > GameState.money:
			add = GameState.money / GameState.FUEL_PRICE
			cost = GameState.money
		GameState.fuel += add
		GameState.money -= cost
	Sfx.pump(_filling)  # гудение насоса, пока льём

	if _filling:
		_status.visible = true
		_status.text = "Заправка… −%d ₽/ед" % int(round(GameState.FUEL_PRICE))
	elif at_pump and full:
		_status.visible = true
		_status.text = "Бак полон"
	elif at_pump and broke:
		_status.visible = true
		_status.text = "Нет денег на топливо"
	else:
		_status.visible = false

	# Окно возврата — когда вернулись к домику после выезда.
	var at_hut := x < HUT_NEAR
	if _left_start and at_hut and not _return_panel.visible:
		_return_info.text = "Бак: %d%%   Деньги: %d ₽" % [int(round(GameState.fuel / maxf(cap, 1.0) * 100.0)), int(round(GameState.money))]
		_return_panel.visible = true
		_controls.visible = false  # на возврате прячем педали/селектор
	elif _return_panel.visible and not at_hut:
		_return_panel.visible = false
		_controls.visible = true

func _update_fuel_bar() -> void:
	var cap := _capacity()
	var frac := clampf(GameState.fuel / maxf(cap, 1.0), 0.0, 1.0)
	_fuel_fill.size.x = 236.0 * frac
	_fuel_fill.color = Color(0.85, 0.3, 0.25) if frac < 0.2 else Color(0.4, 0.8, 0.4)
	_fuel_label.text = "Топливо: %d%%" % int(round(frac * 100.0))
	if _money_label != null:
		_money_label.text = "Деньги: %d ₽   (топливо %d ₽/ед)" % [int(round(GameState.money)), int(round(GameState.FUEL_PRICE))]
