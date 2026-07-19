extends Node2D
## Сцена поездки: грузовик едет от исходной до выбранной на карте точки.
## Дорога ограничена двумя знаками: пересечение стартового возвращает в исходную точку,
## пересечение финишного переносит в пункт назначения и сразу открывает карту.

@onready var truck: RigidBody2D = $Truck
@onready var route_signs: Node2D = $RouteSigns
@onready var start_trigger: Area2D = $RouteSigns/StartTrigger
@onready var end_trigger: Area2D = $RouteSigns/EndTrigger
@onready var menu_panel: Control = $HUD/MenuPanel
## Скорость/расстояние/кнопка карты живут в панели управления (drive_controls.tscn) — берём ссылки
## из неё в _setup_controls (группа TripHudGroup), чтобы их положение правилось в редакторе.
var speed_readout: Label = null
var distance_readout: Label = null
var pause_menu_button: BaseButton = null
@onready var resume_button: Button = $HUD/MenuPanel/Box/ResumeButton
@onready var garage_button: Button = $HUD/MenuPanel/Box/GarageButton
@onready var emergency_fuel_panel: Control = $HUD/EmergencyFuelPanel
@onready var emergency_fuel_box: Panel = $HUD/EmergencyFuelPanel/Box
@onready var emergency_fuel_info: Label = $HUD/EmergencyFuelPanel/Box/Info
@onready var emergency_refuel_button: Button = $HUD/EmergencyFuelPanel/Box/RefuelButton
@onready var emergency_garage_button: Button = $HUD/EmergencyFuelPanel/Box/GarageButton
@onready var road_layer: Node2D = $RoadLayer
@onready var hud: CanvasLayer = $HUD

## Груз текущего рейса: в кузове машины или в прицепе. Заполняется в _setup_cargo.
var cargo: Cargo = null
## Прицеп (если выбран тягач с прицепом). Заполняется в _setup_trailer.
var trailer: Trailer = null
## HUD-баланс денег.
var _money_label: Label = null
## Экранное управление (селектор передач + педали).
var _controls: DriveControls = null
## Уровень земли (верх дороги) на плоских участках, пиксели по Y.
const GROUND_Y := 120.0
## Машина появляется чуть впереди стартового знака, чтобы к нему можно было вернуться задним ходом.
const ROUTE_START_X := 320.0
## За знаком остаётся участок земли, на котором машина успевает пересечь триггер целиком.
const ROUTE_LIMIT_PAD := 240.0
## Финишный знак стоит до геометрического края дороги, чтобы камера не показывала её обрыв.
const END_SIGN_INSET := 420.0
## Высота холмов на холмистом маршруте, пиксели.
const HILL_AMP := 150.0
## Амплитуда лёгких перекатов на «равнинном» маршруте, пиксели (дорога не строго плоская).
const FLAT_ROLL := 26.0
## Длина одного участка покрытия (px) — шаг вариаций «пятен» внутри типа дороги.
const SURFACE_BAND := 600.0
## Амплитуда мелких неровностей асфальта (px). Асфальт остаётся почти гладким,
## а лёгкая фактура не даёт полотну выглядеть идеально ровным. 0 = без мелких неровностей.
@export var asphalt_bump: float = 2.0
## Амплитуда ухабов на плохой грунтовой дороге (px). Волны шире асфальтовых, поэтому
## они ощущаются подвеской, но не вызывают резкой тряски.
@export var rough_road_bump: float = 6.0

## Запасные значения, если сцену запустили напрямую (без выбора на карте).
var route_length: float = 5000.0
var route_name: String = "Точка"
var route_hilly: bool = false
## Тип дороги маршрута ("asphalt"/"mud"/"snow"/"sand") — задаёт базовое покрытие.
var route_surface: String = "asphalt"
var _arrived: bool = false
## Фактическая координата финишного знака; route_length остаётся полной длиной геометрии дороги.
var _route_end_x: float = 0.0
## Авторская дорога этого рейса (Road, нарисованная в редакторе) или null → процедурный рельеф.
var _road: Road = null
## Карта «ключ ребра (GameState.route_edge_key) → сцена дороги». Маршрутов без записи здесь
## строятся процедурно. Добавил дорогу = нарисовал сцену + строку сюда.
const ROADS := {
	"Гараж|Город": "res://scenes/roads/garage_city.tscn",
}

func _ready() -> void:
	if GameState.route_length > 0.0:
		route_length = GameState.route_length
		route_name = GameState.route_name
	route_hilly = GameState.route_hilly
	route_surface = GameState.route_surface

	# Авторская дорога (нарисованная в редакторе) для этого ребра — если есть, она строит
	# полотно и коллизию; иначе рельеф генерится процедурно (_build_ground).
	_load_road()
	if _road == null:
		_build_ground()
	truck.surface_at = _surface_type  # колёса читают покрытие под собой
	_setup_route_endpoints()

	menu_panel.visible = false
	resume_button.pressed.connect(_close_menu)
	garage_button.pressed.connect(_on_garage_pressed)
	emergency_fuel_panel.visible = false
	emergency_refuel_button.pressed.connect(_buy_emergency_fuel)
	emergency_garage_button.pressed.connect(_on_garage_pressed)

	_setup_trailer()
	_setup_cargo()
	_setup_clouds()
	_setup_controls()
	_setup_net()
	Sfx.bind_truck(truck)  # озвучка хода (двигатель/юз)
	# Если сохранение уже содержит пустой бак, не ждём первого process-кадра:
	# окно должно появиться до того, как игрок успеет взаимодействовать со сценой.
	if GameState.fuel <= 0.0:
		_show_emergency_fuel()

## Ставим оба знака точно на поверхность дороги. Машина начинает между ними, поэтому
## стартовый триггер срабатывает только после осознанного движения назад.
func _setup_route_endpoints() -> void:
	truck.place_on_surface(ROUTE_START_X, Callable(self, "_surface_y"))
	truck.limit_min_x = -ROUTE_LIMIT_PAD
	truck.limit_max_x = route_length + ROUTE_LIMIT_PAD
	start_trigger.position = Vector2(0.0, _surface_y(0.0))
	_route_end_x = maxf(route_length - END_SIGN_INSET, ROUTE_START_X + ROUTE_LIMIT_PAD)
	end_trigger.position = Vector2(_route_end_x, _surface_y(_route_end_x))
	# Земля создаётся динамически; возвращаем знаки поверх неё, но оставляем позади машины.
	move_child(route_signs, truck.get_index())
	start_trigger.body_entered.connect(_on_route_trigger_entered.bind(false))
	end_trigger.body_entered.connect(_on_route_trigger_entered.bind(true))

func _exit_tree() -> void:
	Sfx.bind_truck(null)

## Небо генерится случайно, но сид завязан на маршрут: на одном маршруте небо одинаковое,
## на разных — разное (и одинаковое у всех в конвое). См. cloud_sky.gd.
func _setup_clouds() -> void:
	var sky := get_node_or_null("CloudSky") as CloudSky
	if sky == null:
		return
	var key := "%s>%s|%d" % [GameState.route_from, GameState.route_name, int(GameState.route_length)]
	sky.generate(key.hash())

## Сетевая синхронизация (только онлайн): рассылаем своё состояние и показываем чужие машины,
## едущие тот же отрезок в ту же сторону (совпадает GameState.route_key). См. drive_net_sync.gd.
func _setup_net() -> void:
	if not Net.is_online:
		return
	var sync := DriveNetSync.new()
	sync.name = "NetSync"
	add_child(sync)
	# Кадр координат и рельеф детерминированы из параметров отрезка; чужие машины сажаем
	# на локальный рельеф через сэмплер высоты _surface_y (см. drive_net_sync.gd).
	sync.setup(truck, GameState.route_key(), GameState.route_edge_key(),
			Callable(self, "_surface_y"))

## Экранное управление: селектор передач (P/R/1/2/D) + педали газ/тормоз.
func _setup_controls() -> void:
	var ctrl_scene: PackedScene = load("res://scenes/ui/drive_controls.tscn")
	_controls = ctrl_scene.instantiate() as DriveControls
	hud.add_child(_controls)
	hud.move_child(menu_panel, hud.get_child_count() - 1)
	hud.move_child(emergency_fuel_panel, hud.get_child_count() - 1)
	_controls.setup(truck)  # включает приборку и группу TripHudGroup/TopHUD
	# Берём ссылки на узлы TripHudGroup из панели — их положение правится в редакторе.
	speed_readout = _controls.speed_readout
	distance_readout = _controls.distance_readout
	pause_menu_button = _controls.pause_menu_button
	_money_label = _controls.money_readout
	_update_money_hud()
	_controls.update_route_progress(truck.global_position.x, _route_end_x)
	_controls.set_cargo_weight(_current_cargo_weight())
	_controls.map_requested.connect(_toggle_map)
	_controls.garage_requested.connect(_on_garage_pressed)

func _update_money_hud() -> void:
	if _money_label != null:
		_money_label.text = "%d" % int(round(GameState.money))

## Цепляем выбранный или штатный прицеп: отдельное физ-тело + PinJoint2D
## в точке фаркопа, чтобы прицеп складывался на рельефе.
func _setup_trailer() -> void:
	trailer = TrailerFactory.attach(
		self,
		truck,
		GameState.selected_truck,
		GameState.selected_trailer,
		Callable(self, "_surface_y")
	)

## Грузим сыпучий товар туда, где он был загружен на источнике: в кузов или в прицеп.
## Без груза едем порожняком — счётчика груза в HUD нет.
func _setup_cargo() -> void:
	if GameState.cargo_total_tons() <= 0.0:
		return  # порожний рейс — груз не спавним
	var target_body: RigidBody2D = truck
	var target_bay := VehicleDB.get_bay(GameState.selected_truck)
	if GameState.cargo_target == "trailer":
		var trailer_id := VehicleDB.trailer_for_truck(
			GameState.selected_truck,
			GameState.selected_trailer
		)
		var trailer_bay := VehicleDB.get_trailer_bay(trailer_id)
		if trailer != null and not trailer_bay.is_empty():
			target_body = trailer
			target_bay = trailer_bay
	if target_bay.is_empty():
		return

	cargo = Cargo.new()
	cargo.name = "Cargo"
	add_child(cargo)  # поверх машины — груз виден в кузове

	cargo.setup_mixed_on_body(
		target_body,
		target_bay,
		GameState.cargo_contents,
		GameState.cargo_layout
	)

## Тип покрытия под точкой x. Весь маршрут одного характера (base = тип дороги),
## с самого старта и до конца, внутри — детерминированные «пятна» (patch): наледь
## на снегу/грязи, укатанная колея на песке. Сэмплер для колёс (см. truck.gd).
func _surface_type(x: float) -> int:
	if _road != null:
		return _road.surface_type_at(x)
	var base := Surface.base_of(route_surface)
	if base == Surface.Type.ASPHALT:
		return Surface.Type.ASPHALT
	# Каждый 3-й участок — пятно, остальное — базовое покрытие. Без RNG → стабильно.
	# Индекс участка считаем в координате дороги — пятна совпадают для обоих направлений.
	var idx := int(maxf(x, 0.0) / SURFACE_BAND)
	if idx % 3 == 2:
		var patch := _route_patch_surface(base)
		# Скользкие пятна (лёд) не кладём на крутой подъём — иначе гружёная связка
		# залипает на склоне (см. критерий проходимости). На уклоне держим базу.
		if Surface.grip(patch) < 0.4 and _slope_steep(x):
			return base
		return patch
	return base

## Крут ли уклон поверхности в точке x (по профилю _surface_y). На плоском маршруте — нет.
func _slope_steep(x: float) -> bool:
	if not route_hilly:
		return false
	return absf((_surface_y(x + 24.0) - _surface_y(x)) / 24.0) > 0.15

## «Пятно» внутри маршрута данного характера (вариация в пределах типа дороги).
## Лёд кладём ТОЛЬКО на снег (наледь — это естественно); на грязи и песке льда нет
## (грязь — однородная, песок — укатанная твёрдая колея).
func _route_patch_surface(base: int) -> int:
	match base:
		Surface.Type.SNOW: return Surface.Type.ICE  # наледь на снегу
		Surface.Type.SAND: return Surface.Type.ASPHALT  # укатанная твёрдая колея
		_: return base  # грязь и прочее — без скользких пятен

func _current_cargo_weight() -> float:
	var weight := 0.0
	var truck_body := truck as Truck
	if truck_body != null:
		weight += truck_body.extra_load
	if trailer != null:
		weight += trailer.extra_load
	return weight

## Высота поверхности земли по X. Плоско у гаража и у точки назначения (чтобы
## здания стояли ровно и гружёная связка успела разогнаться по покрытию маршрута
## перед подъёмами). В середине — перекаты: на холмистом маршруте крупные холмы +
## мелкие неровности (дорога не строго пологая, с буграми, как на референсе), на
## «равнинном» — лёгкая волнистость. Оба направления одного ребра используют одну
## и ту же координату дороги: обратный маршрут больше не зеркалится.
func _surface_y(x: float) -> float:
	if _road != null:
		return _road.height_at(x)
	var margin := 1200.0
	var env := minf(smoothstep(0.0, margin, x), smoothstep(0.0, margin, route_length - x))
	var y: float
	if not route_hilly:
		# Едва заметные пологие перекаты — дорога «дышит», но без подъёмов.
		var roll := sin(x * 0.0016 + 0.6) * 0.7 + sin(x * 0.0037 + 2.1) * 0.3
		y = GROUND_Y - FLAT_ROLL * env * roll
	else:
		# Крупные холмы + мелкая неровность сверху (бугры/впадины), оставаясь проходимыми.
		var h := sin(x * 0.0021) * 0.55 + sin(x * 0.0009 + 1.7) * 0.35 + sin(x * 0.0050 + 0.5) * 0.18
		y = GROUND_Y - HILL_AMP * env * h
	# Фактура покрытия поверх общего профиля; env гасит её у краёв маршрута.
	if asphalt_bump > 0.0 and route_surface == "asphalt":
		y -= asphalt_bump * env * _road_bump(x)
	elif rough_road_bump > 0.0 and route_surface == "mud":
		y -= rough_road_bump * env * _rough_road_bump(x)
	return y

## Псевдослучайные мелкие ухабы полотна, нормировано ≈ −1..1. Сумма несоизмеримых синусов —
## нерегулярная, но детерминированная неровность; длины волн ≥ ~120px, чтобы их
## ловила и подвеска (рейкаст 120 Гц), и сетка профиля (шаг 24px), не вызывая тряски-алиаса.
func _road_bump(x: float) -> float:
	return sin(x * 0.0130 + 1.3) * 0.50 \
		+ sin(x * 0.0270 + 4.2) * 0.32 \
		+ sin(x * 0.0510 + 0.7) * 0.18

## Плавные нерегулярные ухабы грунтовки. Более длинные волны, чем у асфальта,
## не создают частых ударов по колёсам и безопасны для груза.
func _rough_road_bump(x: float) -> float:
	return sin(x * 0.0080 + 0.4) * 0.52 \
		+ sin(x * 0.0150 + 3.1) * 0.30 \
		+ sin(x * 0.0250 + 5.0) * 0.18

## Запас земли за краями маршрута (площадки у гаража/точки), пиксели.
const GROUND_PAD := 300.0
## Толщина дорожного ПОЛОТНА (полосы покрытия вдоль поверхности), пиксели. Тело земли
## под ним — грунт, покрытие лежит только на верхней полосе (как настоящая
## дорога), а не заливает всю толщу.
const ROAD_BAND_W := 40.0
## Срез грунта под дорогой (как на референсе): тёмная земля под полотном, ещё темнее
## глубже, тонкая тёмная кромка по самому верху. Дорога — тёмное полотно (цвет покрытия),
## под ним — ЯРКАЯ тёплая «губа»-обочина (лит край насыпи) = чёткая светлая граница.
const GROUND_DIRT_TOP := Color(0.19, 0.16, 0.13)
const GROUND_DIRT_DEEP := Color(0.12, 0.10, 0.09)
const GROUND_RIM := Color(0.08, 0.06, 0.05)
## Светлая кромка-обочина под полотном (лит край насыпи) — чёткая граница дороги.
const ROAD_SHOULDER := Color(0.74, 0.62, 0.41)
## Толщина верхнего слоя почвы, пиксели.
const TOPSOIL_W := 150.0

## Земля как StaticBody2D с коллизией по профилю высот. Срез грунта слоистый (как на
## референсе): глубокий тёмный грунт, тёплый верхний слой почвы, рассыпанные комья/камни
## для фактуры; сверху — дорожное полотно цвета покрытия (с пятнами вариаций) и тёмная
## кромка-граница. Параллакс-асфальт не используем — дорогу рисует тело земли. Фон
## (небо/облака/холмы) остаётся прежним. Грузовик едет по верху земли.
## Грузит нарисованную в редакторе дорогу для ребра рейса (если она есть в ROADS). Дорога
## сама строит полотно/насыпь/обочину и коллизию; оба направления одного ребра используют
## этот профиль в одной ориентации.
func _load_road() -> void:
	var path: String = ROADS.get(GameState.route_edge_key(), "")
	if path == "" or not ResourceLoader.exists(path):
		return
	var scene: PackedScene = load(path)
	_road = scene.instantiate() as Road
	if _road == null:
		return
	add_child(_road)
	move_child(_road, truck.get_index())  # земля под грузовиком, но над фоном
	road_layer.visible = false  # дорогу рисует Road, не плоский параллакс

func _build_ground() -> void:
	var ground := StaticBody2D.new()
	ground.name = "Ground"

	# Верхняя кромка: сэмплируем профиль с запасом за края маршрута.
	var top := PackedVector2Array()
	var x := -GROUND_PAD
	var end := route_length + GROUND_PAD
	# Мелкий шаг — гладкая нормаль пола: иначе грузовик «цепляется» за крупные
	# сегменты и не трогается на склоне, даже когда скат превышает трение.
	while x < end:
		top.append(Vector2(x, _surface_y(x)))
		x += 24.0
	top.append(Vector2(end, _surface_y(end)))

	# Замыкаем полигон вниз — получаем сплошную землю под поверхностью.
	var poly := PackedVector2Array(top)
	poly.append(Vector2(end, 2000.0))
	poly.append(Vector2(-GROUND_PAD, 2000.0))

	var col := CollisionPolygon2D.new()
	col.polygon = poly
	ground.add_child(col)

	road_layer.visible = false  # дорогу рисуем телом земли, не плоским параллаксом

	# Слои снизу вверх: глубокий грунт → тёплый верхний слой → комья → полотно → кромка.
	var fill := Polygon2D.new()
	fill.polygon = poly
	fill.color = GROUND_DIRT_DEEP
	ground.add_child(fill)

	_build_topsoil(ground, top)
	_build_dirt_specks(ground)
	_build_shoulder(ground, top)  # светлая «губа» под полотном (рисуем ДО полотна)
	_build_road_surface(ground)  # полоса покрытия по всей длине + пятна вариаций
	_build_ground_rim(ground, top)

	add_child(ground)
	# Рисуем землю под грузовиком (но над фоном): ставим её прямо перед Truck.
	move_child(ground, truck.get_index())

## Единичная нормаль «вниз» (в грунт) поверхности в точке x — конечная разность профиля.
## Слои дороги смещаем ВДОЛЬ неё, а не по вертикали: иначе на уклоне вертикальный сдвиг даёт
## разный горизонтальный «увод» у слоёв с разным offset, и они разъезжаются вбок относительно
## перпендикулярного полотна (Line2D). Совпадает с road.gd._down_normals.
func _surface_normal_at(x: float) -> Vector2:
	var dy := _surface_y(x + 12.0) - _surface_y(x - 12.0)
	var dir := Vector2(24.0, dy).normalized()
	return Vector2(-dir.y, dir.x)  # поворот вправо-идущего направления на +90° = «вниз»

## Тёплый верхний слой почвы — лента под поверхностью (верхний край = профиль земли,
## нижний — на TOPSOIL_W вдоль нормали). Даёт слоистый вид среза грунта.
func _build_topsoil(parent: Node2D, top: PackedVector2Array) -> void:
	var band := PackedVector2Array(top)
	for i in range(top.size() - 1, -1, -1):
		band.append(top[i] + _surface_normal_at(top[i].x) * TOPSOIL_W)
	var p := Polygon2D.new()
	p.polygon = band
	p.color = GROUND_DIRT_TOP
	parent.add_child(p)

## Светлая обочина-«губа» сразу под дорожным полотном — лит край насыпи. Рисуется ДО
## полотна, чуть ниже него, так что снизу выглядывает яркой полосой = чёткая граница.
func _build_shoulder(parent: Node2D, top: PackedVector2Array) -> void:
	var line := Line2D.new()
	var pts := PackedVector2Array()
	for q in top:
		pts.append(q + _surface_normal_at(q.x) * ROAD_BAND_W)
	line.points = pts
	line.width = 14.0
	line.default_color = ROAD_SHOULDER
	parent.add_child(line)

## Комья/камни в грунте — детерминированные пятна (тёмные и светлые) для фактуры среза.
func _build_dirt_specks(parent: Node2D) -> void:
	var lo := -GROUND_PAD
	var hi := route_length + GROUND_PAD
	var x := lo + 50.0
	var i := 0
	while x < hi:
		var depth := 26.0 + _hash01(i * 1.7) * (TOPSOIL_W + 130.0)
		var rx := 6.0 + _hash01(i * 2.3) * 13.0
		var ry := rx * (0.55 + _hash01(i * 3.1) * 0.45)
		var dark := (i % 2) == 0
		var blob := Polygon2D.new()
		blob.polygon = _oval(rx, ry, 7)
		blob.position = Vector2(x + _hash01(i * 5.0) * 36.0, _surface_y(x) + depth)
		blob.color = GROUND_DIRT_DEEP.darkened(0.2) if dark else GROUND_DIRT_TOP.lightened(0.12)
		parent.add_child(blob)
		x += 92.0
		i += 1


## Дорожное полотно: полоса покрытия толщиной ROAD_BAND_W вдоль профиля поверхности,
## на всю длину трассы (с площадками). Базовое покрытие и пятна (лёд/укатка) рисуются
## одной непрерывной лентой — склеиваем подряд идущие одинаковые участки и красим
## каждый своим цветом, поэтому полотно ВСЕГДА совпадает с _surface_type.
func _build_road_surface(parent: Node2D) -> void:
	var step := 48.0
	var lo := -GROUND_PAD
	var hi := route_length + GROUND_PAD
	var seg_start := lo
	var seg_t := _surface_type(lo)
	var x := lo + step
	while x < hi:
		var t := _surface_type(x)
		if t != seg_t:
			_emit_surface_band(parent, seg_start, x, seg_t)
			seg_start = x
			seg_t = t
		x += step
	_emit_surface_band(parent, seg_start, hi, seg_t)

## Одна полоса полотна [a, b] по профилю поверхности (верхняя кромка полосы ≈ профиль,
## полоса уходит вниз на ROAD_BAND_W — колёса стоят на её верхе).
func _emit_surface_band(parent: Node2D, a: float, b: float, t: int) -> void:
	var line := Line2D.new()
	var pts := PackedVector2Array()
	var y_off := ROAD_BAND_W * 0.5 - 3.0
	var sx := a
	while sx < b:
		pts.append(Vector2(sx, _surface_y(sx)) + _surface_normal_at(sx) * y_off)
		sx += 24.0
	pts.append(Vector2(b, _surface_y(b)) + _surface_normal_at(b) * y_off)
	line.points = pts
	line.width = ROAD_BAND_W
	line.default_color = Surface.color(t)
	parent.add_child(line)

## Тёмная кромка по верху земли — чёткая граница дороги (тёмный край среза грунта).
## Рисуется поверх полотна, поэтому всегда читается как ровная линия границы.
func _build_ground_rim(parent: Node2D, top: PackedVector2Array) -> void:
	var rim := Line2D.new()
	var pts := PackedVector2Array()
	for p in top:
		pts.append(p - _surface_normal_at(p.x) * 2.0)
	rim.points = pts
	rim.width = 6.0
	rim.default_color = GROUND_RIM
	rim.joint_mode = Line2D.LINE_JOINT_ROUND
	parent.add_child(rim)

## Детерминированный псевдо-случай 0..1 от семени (для фактуры грунта, без RNG-состояния).
func _hash01(v: float) -> float:
	return fposmod(sin(v * 12.9898 + 7.13) * 43758.5453, 1.0)

## Точки выпуклого овала (n-угольник) с полуосями rx/ry вокруг (0,0).
func _oval(rx: float, ry: float, n: int) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for k in n:
		var a := TAU * float(k) / float(n)
		pts.append(Vector2(cos(a) * rx, sin(a) * ry))
	return pts

func _process(_delta: float) -> void:
	# Груз в прицепе физически утяжеляет состав, а тягачу передаём его текущую массу ещё и
	# для расчёта сопротивления/букса. Если часть сырья выпала, Cargo уменьшит extra_load.
	var truck_body := truck as Truck
	if truck_body != null:
		truck_body.towed_load = trailer.extra_load if trailer != null else 0.0

	if speed_readout != null:
		var kmh := int(round(absf(truck.ground_speed) / 10.0))
		speed_readout.text = "Скорость: %d км/ч" % kmh

	if distance_readout != null:
		var remaining := maxf(_route_end_x - truck.global_position.x, 0.0)
		distance_readout.text = "До «%s»: %d м" % [route_name, int(round(remaining / 10.0))]

	if _controls != null:
		_controls.update_route_progress(truck.global_position.x, _route_end_x)
		_controls.set_cargo_weight(_current_cargo_weight())

	if not _arrived and GameState.fuel <= 0.0 and not emergency_fuel_panel.visible:
		_show_emergency_fuel()

func _show_emergency_fuel() -> void:
	var capacity := float(GameState.effective_truck(GameState.selected_truck).get("fuel_capacity", 60.0))
	var missing := maxf(capacity - GameState.fuel, 0.0)
	var price := GameState.roadside_fuel_price()
	var units := minf(missing, maxf(GameState.money, 0.0) / price)
	var cost := units * price
	if units > 0.0:
		emergency_fuel_info.text = (
			"Аварийная цена: %d ₽/ед. (×%d)\n" % [int(round(price)), int(GameState.ROADSIDE_FUEL_MULTIPLIER)]
			+ "Будет залито: %.1f из %.1f ед.\nСтоимость: %d ₽" % [units, missing, int(round(cost))]
		)
		emergency_refuel_button.text = "Заправить %.1f ед." % units
		emergency_refuel_button.disabled = false
	else:
		emergency_fuel_info.text = (
			"Аварийная цена: %d ₽/ед. (×%d)\n" % [int(round(price)), int(GameState.ROADSIDE_FUEL_MULTIPLIER)]
			+ "Недостаточно средств для дозаправки."
		)
		emergency_refuel_button.text = "Недостаточно средств"
		emergency_refuel_button.disabled = true
	if _controls != null:
		_controls.set_hud_visible(false)
	hud.move_child(emergency_fuel_panel, hud.get_child_count() - 1)
	emergency_fuel_panel.visible = true
	get_tree().paused = true

func _buy_emergency_fuel() -> void:
	Sfx.play("click")
	var purchase := GameState.buy_roadside_fuel()
	if float(purchase.get("units", 0.0)) <= 0.0:
		_show_emergency_fuel()
		return
	_update_money_hud()
	emergency_fuel_panel.visible = false
	if _controls != null:
		_controls.set_hud_visible(true)
	get_tree().paused = false

func _on_route_trigger_entered(body: Node2D, at_destination: bool) -> void:
	if body != truck or _arrived:
		return
	_finish_route(route_name if at_destination else GameState.route_from)

func _finish_route(target_node: String) -> void:
	_arrived = true
	# Пустой route_from возможен только при прямом запуске drive.tscn из редактора.
	GameState.current_node = target_node if not target_node.is_empty() else GameState.current_node
	# Груз НЕ продаётся при прибытии — отгрузка идёт на карте в диалоге точки, которая его
	# принимает (см. map.gd / GameState.deliver_to_node). Перед сменой сцены фиксируем каждый
	# материал, который физически остался в кузове/прицепе.
	if cargo != null:
		var delivered_contents := cargo.tons_on_board()
		GameState.set_cargo_state(
			delivered_contents,
			GameState.cargo_target,
			cargo.layout_on_board()
		)
	# Автосейв: выбранная сторона дороги, топливо после поездки и фактически оставшийся груз.
	GameState.save_game()
	get_tree().paused = false
	GameState.map_view_only = false
	Sfx.bind_truck(null)
	Net.clear_remote_for_scene()
	# Сигнал приходит во время шага физики, поэтому смену сцены откладываем до безопасной фазы.
	get_tree().call_deferred("change_scene_to_file", "res://scenes/gameplay/map.tscn")

func _toggle_map() -> void:
	if _controls == null:
		return
	Sfx.play("click")
	if _controls.is_drive_map_visible():
		_controls.hide_drive_map()
		get_tree().paused = false
		return
	GameState.route_progress_x = truck.global_position.x
	if _controls.show_drive_map():
		get_tree().paused = true

func _close_menu() -> void:
	menu_panel.visible = false
	if _controls != null and not _arrived:
		_controls.set_hud_visible(true)
	get_tree().paused = false

## Прерываем рейс и возвращаемся в гараж. Текущую точку сохраняем: гараж доступен
## из любого узла карты и не должен телепортировать игрока в город.
func _on_garage_pressed() -> void:
	get_tree().paused = false
	Sfx.bind_truck(null)
	Net.clear_remote_for_scene()
	get_tree().change_scene_to_file("res://scenes/ui/garage.tscn")
