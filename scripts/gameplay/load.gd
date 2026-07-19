extends Node2D
## Сцена погрузки сыпучего груза: связка появляется прицепом под погрузчиком, а знаки
## по обоим краям дороги возвращают на карту в ту же точку. Материалы добавляются в
## GameState.cargo_contents и вместе грузятся в поездке (см. drive.gd).

@onready var truck: RigidBody2D = $Truck
@onready var hud: CanvasLayer = $HUD
@onready var loading_site: Node2D = $LoadingSite
@onready var commodity_in_nozzle: Polygon2D = $LoadingSite/CommodityInNozzle
@onready var exit_signs: Node2D = $ExitSigns
@onready var left_exit: Area2D = $ExitSigns/LeftExit
@onready var right_exit: Area2D = $ExitSigns/RightExit
@onready var _load_btn: TextureButton = $HUD/LoadButton
@onready var _status: Label = $HUD/StatusLabel
@onready var map_button: TextureButton = $HUD/MapButton

const GROUND_Y := 120.0
const ROAD_START := -260.0
const ROAD_END := 1800.0
const CHUTE_MOUTH_LOCAL := Vector2(0.0, -34.0) # точка выпадения относительно LoadingSite
const LOAD_ZONE_MARGIN := 56.0 # запас по краям кузова/прицепа для включения погрузки
## Интервал между падающими кусками угля при удержании (с).
const POUR_INTERVAL := 0.12
var _controls: DriveControls = null
var _truck_cargo: Cargo = null
var _trailer_cargo: Cargo = null
var _trailer: Trailer = null
var _load_held := false
var _load_keyboard_active := false

var _has_bed := false
var _truck_bay: Dictionary = {}
var _trailer_bay: Dictionary = {}
var _active_target := "truck"
var _locked_target := ""
var _pour_cd := 0.0
var _leaving_scene := false

## Что грузим и откуда (заданы на карте в диалоге точки, см. GameState.load_*).
var _commodity := "coal"
var _cap_tons := -1.0        # жёсткий лимит тонн (-1 = без лимита, как сырьевой источник)
var _src_node := ""
var _initial_commodity_tons := 0.0

func _ready() -> void:
	GameState.ensure_fuel()
	GameState.fuel = maxf(GameState.fuel, 4.0)  # резерв, чтобы доехать до течки

	_commodity = GameState.load_commodity if Commodities.has(GameState.load_commodity) else "coal"
	_cap_tons = GameState.load_cap
	_src_node = GameState.load_node
	_initial_commodity_tons = GameState.cargo_tons_of(_commodity)

	truck.limit_min_x = 0.0

	_build_ground()
	_build_hut()
	_position_trailer_under_loader()
	_setup_trailer()
	_setup_cargo()
	_setup_scene_nodes()

	# Панель управления + приборы (приборка теперь внутри неё). drive_only=false — без
	# расстояния/паузы (на погрузке они не нужны; для манёвра под течкой — режим R).
	var ctrl_scene: PackedScene = load("res://scenes/ui/drive_controls.tscn")
	_controls = ctrl_scene.instantiate() as DriveControls
	hud.add_child(_controls)
	_controls.setup(truck, false)
	# Экшен погрузки должен быть выше полноэкранного HUD управления.
	hud.move_child(_load_btn, hud.get_child_count() - 1)
	hud.move_child(_status, hud.get_child_count() - 1)
	hud.move_child(map_button, hud.get_child_count() - 1)

	Sfx.bind_truck(truck)  # озвучка хода под течкой

func _exit_tree() -> void:
	_load_held = false
	_load_keyboard_active = false
	Sfx.bind_truck(null)

func _setup_trailer() -> void:
	_trailer = TrailerFactory.attach(self, truck, GameState.selected_truck, GameState.selected_trailer)

## Совмещает центр грузового отсека прицепа с горловиной до создания сцепки. Если у
## выбранной машины нет прицепа, тем же способом ставит под погрузчик кузов машины.
func _position_trailer_under_loader() -> void:
	var trailer_id := VehicleDB.trailer_for_truck(
		GameState.selected_truck,
		GameState.selected_trailer
	)
	var bay := VehicleDB.get_trailer_bay(trailer_id)
	if bay.is_empty():
		bay = VehicleDB.get_bay(GameState.selected_truck)
	if bay.is_empty():
		return
	var bay_center := (float(bay["x_min"]) + float(bay["x_max"])) * 0.5
	truck.global_position.x = loading_site.global_position.x - bay_center
	truck.linear_velocity = Vector2.ZERO
	truck.angular_velocity = 0.0

## Сыпучий груз грузим в тот открытый отсек, который стоит под течкой: кузов или прицеп.
func _setup_cargo() -> void:
	var truck_id: String = GameState.selected_truck
	_truck_bay = VehicleDB.get_bay(truck_id)
	if not _truck_bay.is_empty():
		_truck_cargo = _create_cargo_target("TruckCargo", truck, _truck_bay, "truck")

	var trailer_id := _trailer.trailer_id if _trailer != null else ""
	_trailer_bay = VehicleDB.get_trailer_bay(trailer_id)
	if _trailer != null and not _trailer_bay.is_empty():
		_trailer_cargo = _create_cargo_target("TrailerCargo", _trailer, _trailer_bay, "trailer")

	_has_bed = _truck_cargo != null or _trailer_cargo != null
	_active_target = "trailer" if _trailer_cargo != null else "truck"

func _create_cargo_target(
		node_name: String,
		body: RigidBody2D,
		bay: Dictionary,
		target: String
) -> Cargo:
	var cargo_node := Cargo.new()
	cargo_node.name = node_name
	add_child(cargo_node)
	if GameState.cargo_target == target and GameState.cargo_total_tons() > 0.0:
		cargo_node.setup_mixed_on_body(
			body,
			bay,
			GameState.cargo_contents,
			GameState.cargo_layout
		)
	cargo_node.begin_pour_on_body(body, bay, _commodity)
	return cargo_node

## Запас земли за рабочими границами сцены позволяет грузовику пересечь триггер знака
## до края коллизии дороги.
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

## В сцене лежат все элементы, положение которых удобно править в редакторе:
## погрузчик, оба знака, кнопка погрузки, статус и верхняя кнопка карты.
func _setup_scene_nodes() -> void:
	commodity_in_nozzle.color = Commodities.color_of(_commodity)
	_load_btn.visible = false
	_load_btn.button_down.connect(func() -> void: _load_held = true)
	_load_btn.button_up.connect(func() -> void: _load_held = false)
	_status.visible = false
	map_button.pressed.connect(_on_map_pressed)
	left_exit.body_entered.connect(_on_exit_sign_entered)
	right_exit.body_entered.connect(_on_exit_sign_entered)
	# Земля создаётся динамически; знаки оставляем под машиной. Погрузчик находится
	# на переднем плане благодаря z_index узла LoadingSite в сцене.
	move_child(exit_signs, truck.get_index())

func _chute_mouth() -> Vector2:
	return loading_site.to_global(CHUTE_MOUTH_LOCAL)

func _target_under_chute(body: RigidBody2D, bay: Dictionary) -> bool:
	if body == null or bay.is_empty():
		return false
	var local := body.to_local(_chute_mouth())
	return local.x >= float(bay["x_min"]) - LOAD_ZONE_MARGIN \
		and local.x <= float(bay["x_max"]) + LOAD_ZONE_MARGIN

func _target_distance(body: RigidBody2D, bay: Dictionary) -> float:
	if body == null or bay.is_empty():
		return INF
	var local := body.to_local(_chute_mouth())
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

func _loaded_for_target(target: String) -> float:
	var cargo_node := _cargo_for_target(target)
	return cargo_node.commodity_tons_on_board(_commodity) if cargo_node != null else 0.0

func _total_for_target(target: String) -> float:
	var cargo_node := _cargo_for_target(target)
	return cargo_node.total_tons_on_board() if cargo_node != null else 0.0

func _loaded_total() -> float:
	return _loaded_for_target("truck") + _loaded_for_target("trailer")

func _best_loaded_target() -> String:
	if _locked_target != "" and _total_for_target(_locked_target) > 0.0:
		return _locked_target
	var truck_loaded := _total_for_target("truck")
	var trailer_loaded := _total_for_target("trailer")
	if trailer_loaded > truck_loaded:
		return "trailer"
	if truck_loaded > 0.0:
		return "truck"
	return "trailer" if trailer_loaded > 0.0 else ""

func _physics_process(delta: float) -> void:
	# Во время погрузки тягач сразу чувствует растущий вес сырья в прицепе.
	var truck_body := truck as Truck
	if truck_body != null:
		truck_body.towed_load = _trailer.extra_load if _trailer != null else 0.0

	var target := _choose_load_target()
	if target != "":
		_active_target = target

	# Открытый отсек под течкой: сопло попадает в диапазон кузова/прицепа, машина почти стоит.
	# Для сырьевого источника жёсткого лимита нет — грузим, сколько влезет; лишний груз пересыпается через
	# борта (естественный «потолок» — кузов переполняется и уголь падает на дорогу).
	var aligned := target != ""
	var slow := absf(truck.ground_speed) < 40.0
	# Лимит склада задан в тоннах; небольшой допуск защищает от погрешности float.
	var loaded_from_source := maxf(_loaded_total() - _initial_commodity_tons, 0.0)
	var at_cap := _cap_tons >= 0.0 and loaded_from_source >= _cap_tons - 0.0001
	var can_load := _has_bed and aligned and slow and not at_cap

	_load_btn.visible = can_load
	if not can_load:
		_load_held = false
		_load_keyboard_active = false
	# Экранную кнопку удерживают, клавиша F переключает погрузку первым/повторным нажатием.
	if can_load and (_load_held or _load_keyboard_active):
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

	if _controls != null:
		_controls.set_cargo_weight(_current_cargo_weight())

## Фактическая масса кусков, которые сейчас лежат в кузове и прицепе. Cargo обновляет
## extra_load по физическому положению груза, поэтому прибор также уменьшается при выпадении.
func _current_cargo_weight() -> float:
	var weight := 0.0
	var truck_body := truck as Truck
	if truck_body != null:
		weight += truck_body.extra_load
	if _trailer != null:
		weight += _trailer.extra_load
	return weight

## Роняет один кусок угля из горловины течки в выбранный открытый отсек.
func _drop_lump(target: String) -> void:
	var cargo_node := _cargo_for_target(target)
	if cargo_node == null:
		return
	var mouth := _chute_mouth()
	mouth.x += randf_range(-10.0, 10.0)
	cargo_node.spawn_lump(mouth, _commodity)
	Sfx.play("pour")  # стук падающего угля

## Фиксирует загруженный товар в GameState. Если грузили продукт со склада точки
## (_src_node), списывает только фактически добавленное количество.
func _save_loaded_cargo() -> void:
	var target := _best_loaded_target()
	var contents := _collect_cargo_contents()
	if not contents.is_empty():
		var cargo_node := _cargo_for_target(target)
		var layout := cargo_node.layout_on_board() if cargo_node != null else []
		GameState.set_cargo_state(contents, target, layout)
		var loaded_from_source := maxf(
			float(contents.get(_commodity, 0.0)) - _initial_commodity_tons,
			0.0
		)
		if _src_node != "" and GameState.node_stock_tons(_src_node, _commodity) > 0.0:
			var removed := minf(
				loaded_from_source,
				GameState.node_stock_tons(_src_node, _commodity)
			)
			GameState._add_node_stock_tons(_src_node, _commodity, -removed)
	else:
		GameState.clear_cargo()
	GameState.save_game()  # автосейв: загруженный сыпучий груз сохранён

func _on_exit_sign_entered(body: Node2D) -> void:
	if body != truck:
		return
	_leave_scene("res://scenes/gameplay/map.tscn")

func _on_map_pressed() -> void:
	Sfx.play("click")
	_leave_scene("res://scenes/gameplay/map.tscn")

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and (event as InputEventKey).echo:
		return
	if event.is_action_pressed("context_action"):
		if _load_keyboard_active or _load_btn.visible:
			_load_keyboard_active = not _load_keyboard_active
			Sfx.play("click")
			get_viewport().set_input_as_handled()
	elif event.is_action_pressed("toggle_map") or event.is_action_pressed("back_close"):
		_on_map_pressed()
		get_viewport().set_input_as_handled()

func _leave_scene(scene_path: String) -> void:
	if _leaving_scene:
		return
	_leaving_scene = true
	_load_held = false
	_load_keyboard_active = false
	_save_loaded_cargo()
	Sfx.bind_truck(null)
	get_tree().call_deferred("change_scene_to_file", scene_path)

func _collect_cargo_contents() -> Dictionary:
	var contents := {}
	for cargo_node in [_truck_cargo, _trailer_cargo]:
		if cargo_node == null:
			continue
		var on_board: Dictionary = cargo_node.tons_on_board()
		for commodity in on_board:
			var tons := float(on_board[commodity])
			contents[commodity] = snappedf(float(contents.get(commodity, 0.0)) + tons, 0.001)
	return contents
