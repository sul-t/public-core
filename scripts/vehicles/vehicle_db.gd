extends RefCounted
class_name VehicleDB
## Справочник техники: машины (TRUCKS) и прицепы (TRAILERS) + построитель визуала.
## Машины рисуются растровыми ассетами из sprites/vehicles, а физика остаётся на
## простых полигонах. WHEEL_Y задаёт стандартную высоту центра, но отдельные оси могут
## иметь собственный Y для точной посадки в арки. Радиус у всех колёс общий — WHEEL_R.
##
## Два вида машин:
##   has_bed = true  — свой кузов, груз возит сам, прицеп не нужен;
##   has_bed = false — тягач, без прицепа груз не везёт.
## Прицепы цепляются только к тягачу и рисуются позади кабины.

## Колёса: стандартный центр по Y и общий радиус.
const WHEEL_Y := 14.0
const WHEEL_R := 18.0

## Слои коллизий (битовые маски). Террейн — bit1, шасси/прицеп — bit2, груз — bit3.
## Лучи подвески маскируются ТОЛЬКО террейном, чтобы не «ехать» по грузу (см. truck.gd).
const LAYER_TERRAIN := 1   # 1 << 0
const LAYER_CHASSIS := 2   # 1 << 1
const LAYER_CARGO := 4     # 1 << 2
const DEFAULT_WHEEL_OVERRIDES_PATH := "res://scripts/vehicles/resources/vehicle_wheels.json"
const USER_WHEEL_OVERRIDES_PATH := "user://vehicle_wheels.json"
static var AVAILABLE_TRUCK_IDS := ["dodge"]

static var _wheel_overrides: Dictionary = {}
static var _wheel_overrides_loaded := false

## Восьмиугольная «шина» радиуса WHEEL_R и светлая «спица» — как в исходном truck.tscn.
## static var (а не const): PackedVector2Array(...) — не константное выражение в GDScript.
static var _TIRE := PackedVector2Array([
	Vector2(18, 0), Vector2(12.73, 12.73), Vector2(0, 18), Vector2(-12.73, 12.73),
	Vector2(-18, 0), Vector2(-12.73, -12.73), Vector2(0, -18), Vector2(12.73, -12.73),
])
static var _SPOKE := PackedVector2Array([
	Vector2(-18, -2.5), Vector2(18, -2.5), Vector2(18, 2.5), Vector2(-18, 2.5),
])
const _TIRE_COLOR := Color(0.12, 0.12, 0.13)
const _SPOKE_COLOR := Color(0.7, 0.72, 0.75)

## Коробка передач по умолчанию (общая, переопределяется полем "gearbox" у машины).
## Передачи НОРМИРОВАНЫ: 1-я = 1.0 и убывают. Сила на колесе = motor_force·момент·ratio,
## так что низкая передача (большой ratio) — больше тяги/меньше скорости, высокая — наоборот.
## Обороты двигателя идут от скорости ведущих колёс, а автомат переключается по дорожной
## скорости и держит передачу при буксе. Верхняя передача выходит на отсечку у max_speed.
static var GEARBOX_DEFAULT := {
	"gears": [1.0, 0.82, 0.70, 0.60],
	"reverse_ratio": 1.2,
	"idle_rpm": 800.0,
	"max_rpm": 6000.0,        # отсечка
	"shift_up_rpm": 5200.0,   # автопереключение вверх (гистерезис с shift_down)
	"shift_down_rpm": 3000.0, # пораньше вниз — держит обороты в полосе момента на подъёмах
	"peak_rpm_frac": 0.45,    # где пик момента (доля ХХ..отсечка); ниже = тяговитее на низах
}

## Машины. Геометрия в локальных координатах грузовика (кабина спереди, +X — вперёд).
## static var (а не const): значения содержат PackedVector2Array(...) — не константно.
static var TRUCKS := {
	"dodge": {
		"name": "Dodge Ram Rebel TRX",
		"has_bed": true,
		"capacity": 8,
		"crate_mass": 0.85,
		"cargo": "Пикап",
		"default_trailer": "dodge_utility",
		"mass": 5.0,
		"max_speed": 760.0,
		"acceleration": 980.0,
		"fuel_capacity": 95.0,
		"fuel_burn": 0.56,
		# Более жёсткая и хорошо демпфированная подвеска: меньше проседает и раскачивается.
		"suspension": {
			"frequency_hz": 5.2,
			"damping_ratio": 0.82,
			"rest_length": 46.0,
			"bump_stop": 16000.0,
		},
		"cab": PackedVector2Array([Vector2(-92, -42), Vector2(96, -42), Vector2(96, 8), Vector2(-92, 8)]),
		"bay": {"x_min": -90.0, "x_max": 8.0, "bottom_y": 8.0, "floor_y": -6.0, "wall_top_y": -28.0, "wall_t": 9.0},
		"bed_color": Color(0.65, 0.18, 0.16),
		"wheels": [Vector2(-68.4, 10.4), Vector2(66.0, 6.8)],
		# Верхний и нижний пределы центра колеса по Y.
		"wheel_vertical_limits": [Vector2(6.4, 14.0), Vector2(2.4, 12.8)],
		"visual": {
			"body": "res://sprites/vehicles/dodge/body.png",
			"body_scale": 0.30,
			"body_offset": Vector2(0, -20),
			"wheel": "res://sprites/vehicles/dodge/wheel.png",
			"wheel_scale": 0.30,
		},
		"gearbox": {
			"gears": [1.1, 0.9, 0.74, 0.62, 0.52],
			"reverse_ratio": 1.3,
			"idle_rpm": 750.0,
			"max_rpm": 6200.0,
			"shift_up_rpm": 5400.0,
			"shift_down_rpm": 3200.0,
			"peak_rpm_frac": 0.42,
		},
	},
	"cartoon": {
		"name": "Cartoon Car",
		"has_bed": true,
		"capacity": 3,
		"crate_mass": 0.6,
		"cargo": "Малый кузов",
		"mass": 2.6,
		"max_speed": 700.0,
		"acceleration": 900.0,
		"fuel_capacity": 45.0,
		"fuel_burn": 0.32,
		"suspension": {"frequency_hz": 3.2, "damping_ratio": 0.52, "rest_length": 40.0},
		"cab": PackedVector2Array([Vector2(-76, -64), Vector2(80, -64), Vector2(80, 8), Vector2(-76, 8)]),
		"bay": {"x_min": -45.0, "x_max": 22.0, "bottom_y": 8.0, "floor_y": -8.0, "wall_top_y": -28.0, "wall_t": 8.0},
		"bed_color": Color(0.9, 0.2, 0.15),
		"wheels": [Vector2(-48, WHEEL_Y), Vector2(52, WHEEL_Y)],
		"visual": {
			"body": "res://sprites/vehicles/cartoon/body.png",
			"body_scale": 0.32,
			"body_offset": Vector2(0, -32),
			"wheel": "res://sprites/vehicles/cartoon/wheel.png",
			"wheel_scale": 0.34,
		},
	},
	"mini": {
		"name": "Mini",
		"has_bed": true,
		"capacity": 2,
		"crate_mass": 0.55,
		"cargo": "Компакт",
		"mass": 2.2,
		"max_speed": 740.0,
		"acceleration": 930.0,
		"fuel_capacity": 42.0,
		"fuel_burn": 0.30,
		"suspension": {"frequency_hz": 3.7, "damping_ratio": 0.56, "rest_length": 36.0},
		"cab": PackedVector2Array([Vector2(-70, -48), Vector2(72, -48), Vector2(72, 8), Vector2(-70, 8)]),
		"bay": {"x_min": -38.0, "x_max": 20.0, "bottom_y": 8.0, "floor_y": -8.0, "wall_top_y": -26.0, "wall_t": 8.0},
		"bed_color": Color(0.9, 0.8, 0.15),
		"wheels": [Vector2(-44, WHEEL_Y), Vector2(48, WHEEL_Y)],
		"visual": {
			"body": "res://sprites/vehicles/mini/body.png",
			"body_scale": 0.28,
			"body_offset": Vector2(0, -32),
			"wheel_back": "res://sprites/vehicles/mini/wheel_back.png",
			"wheel_front": "res://sprites/vehicles/mini/wheel_front.png",
			"wheel_scale": 0.29,
		},
	},
	"school_bus": {
		"name": "School Bus",
		"has_bed": true,
		"capacity": 14,
		"crate_mass": 0.8,
		"cargo": "Автобус",
		"mass": 8.0,
		"max_speed": 560.0,
		"acceleration": 620.0,
		"fuel_capacity": 110.0,
		"fuel_burn": 0.65,
		"suspension": {"frequency_hz": 4.4, "damping_ratio": 0.66, "rest_length": 42.0},
		"cab": PackedVector2Array([Vector2(-122, -48), Vector2(116, -48), Vector2(116, 8), Vector2(-122, 8)]),
		"bay": {"x_min": -116.0, "x_max": 66.0, "bottom_y": 8.0, "floor_y": -8.0, "wall_top_y": -36.0, "wall_t": 10.0},
		"bed_color": Color(0.95, 0.68, 0.06),
		"wheels": [Vector2(-62, WHEEL_Y), Vector2(94, WHEEL_Y)],
		"visual": {
			"body": "res://sprites/vehicles/school_bus/body.png",
			"body_scale": 0.235,
			"body_offset": Vector2(0, -18),
			"wheel": "res://sprites/vehicles/school_bus/wheel.png",
			"wheel_scale": 0.26,
		},
		"gearbox": {
			"gears": [1.2, 0.98, 0.80, 0.66],
			"reverse_ratio": 1.35,
			"idle_rpm": 700.0,
			"max_rpm": 5200.0,
			"shift_up_rpm": 4700.0,
			"shift_down_rpm": 3300.0,
			"peak_rpm_frac": 0.34,
		},
	},
	"swat": {
		"name": "S.W.A.T. Van",
		"has_bed": true,
		"capacity": 10,
		"crate_mass": 0.85,
		"cargo": "Броневэн",
		"mass": 6.5,
		"max_speed": 610.0,
		"acceleration": 720.0,
		"fuel_capacity": 100.0,
		"fuel_burn": 0.62,
		"suspension": {"frequency_hz": 4.0, "damping_ratio": 0.64, "rest_length": 42.0},
		"cab": PackedVector2Array([Vector2(-104, -56), Vector2(104, -56), Vector2(104, 8), Vector2(-104, 8)]),
		"bay": {"x_min": -86.0, "x_max": 58.0, "bottom_y": 8.0, "floor_y": -8.0, "wall_top_y": -38.0, "wall_t": 10.0},
		"bed_color": Color(0.24, 0.25, 0.25),
		"wheels": [Vector2(-74, WHEEL_Y), Vector2(66, WHEEL_Y)],
		"visual": {
			"body": "res://sprites/vehicles/swat/body.png",
			"body_scale": 0.115,
			"body_offset": Vector2(0, -33),
			"flip_h": true,
			"wheel_back": "res://sprites/vehicles/swat/wheel_back.png",
			"wheel_front": "res://sprites/vehicles/swat/wheel_front.png",
			"wheel_scale": 0.12,
		},
	},
}

## Прицепы. Геометрия позади машины (тянутся в −X); Dodge получает штатный бортовой,
## остальные варианты остаются для техники, которой прицеп требуется для груза.
static var TRAILERS := {
	"dodge_utility": {
		"name": "Бортовой Dodge",
		"capacity": 10,
		"cargo": "Сыпучий груз",
		"body": PackedVector2Array([
			Vector2(-258, -34), Vector2(-122, -34),
			Vector2(-122, 5), Vector2(-258, 5),
		]),
		"body_color": Color(0.72, 0.055, 0.045),
		"bay": {"x_min": -252.0, "x_max": -128.0, "bottom_y": 5.0, "floor_y": -8.0, "wall_top_y": -32.0, "wall_t": 8.0},
		"details": [
			{
				"points": PackedVector2Array([
					Vector2(-260, -38), Vector2(-120, -38),
					Vector2(-120, -31), Vector2(-260, -31),
				]),
				"color": Color(0.34, 0.035, 0.03),
			},
			{
				"points": PackedVector2Array([
					Vector2(-245, -25), Vector2(-135, -25),
					Vector2(-135, -4), Vector2(-245, -4),
				]),
				"color": Color(0.58, 0.045, 0.038),
			},
			{
				"points": PackedVector2Array([
					Vector2(-122, -8), Vector2(-104, -3),
					Vector2(-104, 2), Vector2(-130, 2),
				]),
				"color": Color(0.18, 0.18, 0.19),
			},
		],
		# Позиции повторяют центры DodgeRearWheel/DodgeFrontWheel из garage.tscn,
		# пересчитанные из гаражного превью в игровой масштаб нового кузова.
		"wheels": [Vector2(-221.0, 4.4), Vector2(-188.0, 4.4)],
		# Верхний и нижний пределы центра колеса по Y.
		"wheel_vertical_limits": [Vector2(1.2, 9.2), Vector2(1.2, 9.2)],
		"wheel_visual": {
			"path": "res://sprites/vehicles/dodge/wheel.png",
			"scale": 0.25,
		},
		"visual": {
			"body": "res://sprites/vehicles/dodge/trailer_body.png",
			"body_scale": 0.11,
			"body_offset": Vector2(-182, -8),
			"flip_h": true,
		},
		"center_of_mass": Vector2(-190, 5),
	},
	"tent": {
		"name": "Тентованный",
		"capacity": 20,
		"cargo": "Тент",
		"body": PackedVector2Array([Vector2(-188, -56), Vector2(16, -56), Vector2(16, 6), Vector2(-188, 6)]),
		"body_color": Color(0.86, 0.84, 0.78),
		"wheels": [Vector2(-175, WHEEL_Y), Vector2(-140, WHEEL_Y)],  # задняя тележка у хвоста — меньше свес
	},
	"ref": {
		"name": "Рефрижератор",
		"capacity": 18,
		"cargo": "Рефрижератор",
		"body": PackedVector2Array([Vector2(-188, -60), Vector2(16, -60), Vector2(16, 6), Vector2(-188, 6)]),
		"body_color": Color(0.90, 0.93, 0.96),
		"wheels": [Vector2(-175, WHEEL_Y), Vector2(-140, WHEEL_Y)],  # задняя тележка у хвоста — меньше свес
	},
	"cisterna": {
		"name": "Цистерна",
		"capacity": 25,
		"cargo": "Топливо",
		# Скруглённая цистерна (восьмиугольный профиль).
		"body": PackedVector2Array([
			Vector2(-178, -50), Vector2(6, -50), Vector2(16, -38), Vector2(16, -10),
			Vector2(6, 2), Vector2(-178, 2), Vector2(-188, -10), Vector2(-188, -38),
		]),
		"body_color": Color(0.80, 0.82, 0.86),
		"wheels": [Vector2(-175, WHEEL_Y), Vector2(-140, WHEEL_Y)],  # задняя тележка у хвоста — меньше свес
	},
}

## Машина по id (с фолбэком на первую, если id неизвестен).
static func available_truck_ids() -> Array:
	var ids := []
	for id in AVAILABLE_TRUCK_IDS:
		if TRUCKS.has(id):
			ids.append(id)
	return ids

static func is_truck_available(truck_id: String) -> bool:
	return AVAILABLE_TRUCK_IDS.has(truck_id) and TRUCKS.has(truck_id)

static func first_available_truck_id() -> String:
	var ids := available_truck_ids()
	if not ids.is_empty():
		return str(ids[0])
	return str(TRUCKS.keys()[0])

static func get_truck(truck_id: String) -> Dictionary:
	var id := truck_id if TRUCKS.has(truck_id) else str(TRUCKS.keys()[0])
	var data: Dictionary = TRUCKS[id].duplicate(true)
	_load_wheel_overrides()
	if _wheel_overrides.has(id):
		data["wheels"] = (_wheel_overrides[id] as Array).duplicate(true)
	return data

static func save_wheel_override(truck_id: String, wheels: Array) -> bool:
	if not TRUCKS.has(truck_id):
		return false
	_load_wheel_overrides()
	var clean: Array[Vector2] = []
	for w in wheels:
		clean.append(Vector2(w))
	_wheel_overrides[truck_id] = clean
	return _store_wheel_overrides()

static func clear_wheel_override(truck_id: String) -> bool:
	_load_wheel_overrides()
	_wheel_overrides.erase(truck_id)
	return _store_wheel_overrides()

static func _load_wheel_overrides() -> void:
	if _wheel_overrides_loaded:
		return
	_wheel_overrides_loaded = true
	_wheel_overrides = {}
	var path := USER_WHEEL_OVERRIDES_PATH if FileAccess.file_exists(USER_WHEEL_OVERRIDES_PATH) else DEFAULT_WHEEL_OVERRIDES_PATH
	if not FileAccess.file_exists(path):
		return
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	for id in parsed:
		var arr: Variant = parsed[id]
		if typeof(arr) != TYPE_ARRAY:
			continue
		var wheels: Array[Vector2] = []
		for item in arr:
			if typeof(item) == TYPE_ARRAY and (item as Array).size() >= 2:
				wheels.append(Vector2(float(item[0]), float(item[1])))
		if not wheels.is_empty():
			_wheel_overrides[str(id)] = wheels

static func _store_wheel_overrides() -> bool:
	var raw := {}
	for id in _wheel_overrides:
		var wheels_json := []
		for w in _wheel_overrides[id]:
			var pos := Vector2(w)
			wheels_json.append([snappedf(pos.x, 0.1), snappedf(pos.y, 0.1)])
		raw[id] = wheels_json
	var f := FileAccess.open(USER_WHEEL_OVERRIDES_PATH, FileAccess.WRITE)
	if f == null:
		push_warning("Не удалось сохранить координаты колёс: ошибка %d" % FileAccess.get_open_error())
		return false
	f.store_string(JSON.stringify(raw, "\t"))
	f.close()
	return true

## Коробка передач машины: дефолт, перекрытый полем "gearbox" (если есть).
static func get_gearbox(truck_id: String) -> Dictionary:
	var gb := GEARBOX_DEFAULT.duplicate(true)
	var truck := get_truck(truck_id)
	if truck.has("gearbox"):
		for key in truck["gearbox"]:
			gb[key] = truck["gearbox"][key]
	return gb

## Нужен ли выбранной машине прицеп (true только для тягачей без своего кузова).
static func truck_needs_trailer(truck_id: String) -> bool:
	return not get_truck(truck_id)["has_bed"]

## Прицеп, который реально должен быть подключён: штатный для конкретной машины либо
## выбранный игроком для тягача. Dodge использует небольшой бортовой прицеп автоматически.
static func trailer_for_truck(truck_id: String, selected_id: String) -> String:
	var truck := get_truck(truck_id)
	var default_id := str(truck.get("default_trailer", ""))
	if TRAILERS.has(default_id):
		return default_id
	if not truck["has_bed"] and TRAILERS.has(selected_id):
		return selected_id
	return ""

static func hitch_for_truck(truck_id: String) -> Vector2:
	if truck_id == "dodge":
		return Vector2(-104.0, -2.0)
	return HITCH

## Итоговая связка реально с грузом? (свой кузов, либо тягач с выбранным прицепом)
static func has_cargo_space(truck_id: String, trailer_id: String) -> bool:
	if get_truck(truck_id)["has_bed"]:
		return true
	return TRAILERS.has(trailer_id)

## Краткая сводка по связке: «Вместимость: N т · Груз: тип» (или подсказка, что нужен прицеп).
static func combo_summary(truck_id: String, trailer_id: String) -> String:
	var truck: Dictionary = get_truck(truck_id)
	if truck["has_bed"]:
		return "Вместимость: %d т · Груз: %s" % [truck["capacity"], truck["cargo"]]
	if TRAILERS.has(trailer_id):
		var tr: Dictionary = TRAILERS[trailer_id]
		return "Вместимость: %d т · Груз: %s" % [tr["capacity"], tr["cargo"]]
	return "Тягачу нужен прицеп"

## Многострочная сводка физпараметров выбранной связки для гаража: масса, двигатель,
## бак, грузоподъёмность. Чтобы выбор техники в гараже был осмысленным (не декоративным).
static func spec_summary(truck_id: String, trailer_id: String) -> String:
	# Берём ходовые параметры с учётом прокачки — сводка в гараже показывает реальные цифры.
	var truck: Dictionary = GameState.effective_truck(truck_id)
	var mass: float = float(truck.get("mass", 4.0))
	var kmh := int(round(float(truck["max_speed"]) / 10.0))
	var lines: Array[String] = []
	# Масса связки: машина + выбранный либо штатный прицеп (отдельное тело массой ~3 т).
	if trailer_for_truck(truck_id, trailer_id) != "":
		lines.append("Масса: %.0f т (+ прицеп)" % mass)
	else:
		lines.append("Масса: %.0f т" % mass)
	lines.append("Двигатель: тяга %d · до %d км/ч" % [int(truck["acceleration"]), kmh])
	lines.append("Бак: %d л" % int(truck.get("fuel_capacity", 60.0)))
	if truck["has_bed"]:
		lines.append("Грузоподъёмность: %d т" % int(truck["capacity"]))
	elif TRAILERS.has(trailer_id):
		lines.append("Грузоподъёмность: %d т (прицеп)" % int(TRAILERS[trailer_id]["capacity"]))
	else:
		lines.append("Грузоподъёмность: нужен прицеп")
	return "\n".join(lines)

## Строит визуал техники в узле root и возвращает массив колёс (Node2D) для прокрутки.
## Для машины со своим кузовом trailer_id игнорируется.
static func build_vehicle(root: Node2D, truck_id: String, trailer_id: String) -> Array[Node2D]:
	var wheels: Array[Node2D] = []
	var truck: Dictionary = get_truck(truck_id)

	# Прицеп рисуем первым — он позади и должен оказаться под кабиной по слою.
	if not truck["has_bed"] and TRAILERS.has(trailer_id):
		var tr: Dictionary = TRAILERS[trailer_id]
		_add_poly(root, tr["body"], tr["body_color"])
		for pos in tr["wheels"]:
			var wheel := _add_wheel(root, pos)
			_apply_wheel_vertical_limits(wheel, tr, wheels.size())
			wheels.append(wheel)

	var wheel_count: int = truck["wheels"].size()
	if truck.has("visual"):
		_add_body_sprite(root, truck["visual"])
		for i in wheel_count:
			var pos: Vector2 = truck["wheels"][i]
			var wheel := _add_wheel(root, pos, _wheel_visual(truck, i, wheel_count))
			_apply_wheel_vertical_limits(wheel, truck, i)
			wheels.append(wheel)
	else:
		# Открытый кузов (платформа + борта), затем кабина и окно.
		if truck["has_bed"]:
			for poly in _bay_polys(truck["bay"]):
				_add_poly(root, poly, truck["bed_color"])
		_add_poly(root, truck["cab"], truck["cab_color"])
		if truck.has("window"):
			_add_poly(root, truck["window"], Color(0.75, 0.9, 1.0))
		for i in wheel_count:
			var pos: Vector2 = truck["wheels"][i]
			var wheel := _add_wheel(root, pos)
			_apply_wheel_vertical_limits(wheel, truck, i)
			wheels.append(wheel)

	return wheels

## Строит коллизию шасси (RigidBody2D) из полигонов кузова и кабины. Каждый кусок —
## отдельный выпуклый CollisionPolygon2D, поэтому суммарно получается составная выпуклая
## форма, пригодная для физического тела. Низ кабины/кузова (y≈8) выше колёсного контакта,
## так что в покое шасси висит на подвеске и не цепляет землю — только при пробое.
static func build_chassis_collision(root: Node2D, truck_id: String) -> void:
	var truck: Dictionary = get_truck(truck_id)
	if truck.has("bay"):
		# Платформа + борта — это и опора, и стенки, удерживающие груз при норме.
		for poly in _bay_polys(truck["bay"]):
			_add_collision(root, poly)
		_add_cab_collision_around_bay(root, truck["cab"], truck["bay"])
	else:
		_add_collision(root, truck["cab"])

## Данные cab исторически задают общий прямоугольник всего кузова. Для машины с открытым
## грузовым отсеком нельзя добавлять его целиком: он перекроет внутренность bay и при первом
## физическом кадре вытолкнет груз наружу. Оставляем только части шасси перед и за отсеком;
## его дно и борта уже построены отдельными полигонами в _bay_polys.
static func _add_cab_collision_around_bay(
		root: Node2D,
		cab: PackedVector2Array,
		bay: Dictionary
) -> void:
	if cab.is_empty():
		return
	var cab_min := cab[0]
	var cab_max := cab[0]
	for point in cab:
		cab_min.x = minf(cab_min.x, point.x)
		cab_min.y = minf(cab_min.y, point.y)
		cab_max.x = maxf(cab_max.x, point.x)
		cab_max.y = maxf(cab_max.y, point.y)
	var bay_min_x := float(bay["x_min"])
	var bay_max_x := float(bay["x_max"])
	if cab_min.x < bay_min_x:
		_add_collision(root, _rect_points(cab_min.x, cab_min.y, bay_min_x, cab_max.y))
	if cab_max.x > bay_max_x:
		_add_collision(root, _rect_points(bay_max_x, cab_min.y, cab_max.x, cab_max.y))

static func _rect_points(left: float, top: float, right: float, bottom: float) -> PackedVector2Array:
	return PackedVector2Array([
		Vector2(left, top), Vector2(right, top),
		Vector2(right, bottom), Vector2(left, bottom),
	])

static func _add_collision(root: Node2D, points: PackedVector2Array) -> void:
	var col := CollisionPolygon2D.new()
	col.polygon = points
	root.add_child(col)

# ── Кузов и груз ─────────────────────────────────────────────────────────────────
## Размер ящика груза (px) — общий для расчёта посадки и спавна.
const CRATE_SIZE := Vector2(22, 20)
## Размер физического элемента угля (px).
const COAL_SIZE := Vector2(16, 14)

## Паспортная грузоподъёмность используется как единый ориентир шкалы погрузки (тонны).
static func cargo_capacity_tons(truck_id: String) -> float:
	return maxf(float(get_truck(truck_id).get("capacity", 0.0)), 0.0)

static func trailer_capacity_tons(trailer_id: String) -> float:
	if not TRAILERS.has(trailer_id):
		return 0.0
	return maxf(float((TRAILERS[trailer_id] as Dictionary).get("capacity", 0.0)), 0.0)

## Точка сцепки (фаркоп/седло) в локальных координатах тягача — вокруг неё прицеп
## поворачивается на рельефе (PinJoint2D, см. trailer.gd).
const HITCH := Vector2(-10, -2)

## Визуал прицепа (кузов) в узле root + его колёса (Node2D) для прокрутки/подвески.
static func build_trailer(root: Node2D, trailer_id: String) -> Array[Node2D]:
	var wheels: Array[Node2D] = []
	if not TRAILERS.has(trailer_id):
		return wheels
	var tr: Dictionary = TRAILERS[trailer_id]
	if tr.has("visual"):
		_add_body_sprite(root, tr["visual"])
	else:
		_add_poly(root, tr["body"], tr["body_color"])
		for detail in tr.get("details", []):
			_add_poly(root, detail["points"], detail["color"])
	for i in tr["wheels"].size():
		var wheel := _add_wheel(root, tr["wheels"][i], tr.get("wheel_visual", {}))
		_apply_wheel_vertical_limits(wheel, tr, i)
		wheels.append(wheel)
	return wheels

static func trailer_center_of_mass(trailer_id: String) -> Vector2:
	if not TRAILERS.has(trailer_id):
		return Vector2(-90, 8)
	return TRAILERS[trailer_id].get("center_of_mass", Vector2(-90, 8))

## Геометрия выбранного кузова (bay) или пустой словарь, если своего кузова нет.
static func get_bay(truck_id: String) -> Dictionary:
	var truck: Dictionary = get_truck(truck_id)
	return truck.get("bay", {})

## Геометрия грузового отсека прицепа, если он открытый и может принимать сыпучий груз.
static func get_trailer_bay(trailer_id: String) -> Dictionary:
	if not TRAILERS.has(trailer_id):
		return {}
	return (TRAILERS[trailer_id] as Dictionary).get("bay", {})

## Полигоны открытого кузова: [пол, задний борт (−X), передний борт (+X у кабины)].
## Открытый верх — груз вылетает при перевороте/жёстком ударе, борта держат при норме.
static func _bay_polys(bay: Dictionary) -> Array:
	var x0: float = bay["x_min"]
	var x1: float = bay["x_max"]
	var fy: float = bay["floor_y"]
	var by: float = bay["bottom_y"]
	var wt: float = bay["wall_top_y"]
	var t: float = bay["wall_t"]
	var floor := PackedVector2Array([Vector2(x0, fy), Vector2(x1, fy), Vector2(x1, by), Vector2(x0, by)])
	var rear := PackedVector2Array([Vector2(x0, wt), Vector2(x0 + t, wt), Vector2(x0 + t, fy), Vector2(x0, fy)])
	var front := PackedVector2Array([Vector2(x1 - t, wt), Vector2(x1, wt), Vector2(x1, fy), Vector2(x1 - t, fy)])
	return [floor, rear, front]

## Локальные центры ящиков под нужное число (грузоподъёмность техники). Ящики кладутся
## рядами на полу кузова; когда ряд по ширине заполнен — следующий ряд ВЫШЕ (штабель),
## поэтому высокая грузоподъёмность реально поднимает ЦТ и делает связку валкой. Возвращает
## позиции для спавна груза (см. cargo.gd).
static func cargo_slots(truck_id: String, count: int, item_size := CRATE_SIZE) -> Array:
	var bay := get_bay(truck_id)
	if bay.is_empty():
		return []
	return cargo_slots_for_bay(bay, count, item_size)

static func cargo_slots_for_bay(bay: Dictionary, count: int, item_size := CRATE_SIZE) -> Array:
	if bay.is_empty():
		return []
	var inner_min: float = bay["x_min"] + bay["wall_t"]
	var inner_max: float = bay["x_max"] - bay["wall_t"]
	var inner_w: float = inner_max - inner_min
	var pitch: float = item_size.x + 4.0            # элемент + зазор по X
	var per_row: int = maxi(int(inner_w / pitch), 1) # сколько влезает в один ряд
	var n: int = maxi(count, 1)
	var row_h: float = item_size.y + 2.0            # высота ряда (штабель вверх)
	var cy: float = bay["floor_y"] - item_size.y * 0.5 - 1.0  # центр нижнего ряда на полу
	var slots: Array = []
	var i: int = 0
	while i < n:
		var in_row: int = mini(per_row, n - i)      # ящиков в этом ряду (последний — неполный)
		var row: int = i / per_row
		var span: float = (in_row - 1) * pitch
		var start_x: float = (inner_min + inner_max) * 0.5 - span * 0.5
		for col in in_row:
			slots.append(Vector2(start_x + col * pitch, cy - row * row_h))
		i += in_row
	return slots

static func _add_poly(root: Node2D, points: PackedVector2Array, color: Color) -> void:
	var poly := Polygon2D.new()
	poly.polygon = points
	poly.color = color
	root.add_child(poly)

static func _add_body_sprite(root: Node2D, visual: Dictionary) -> void:
	var tex := load(str(visual["body"])) as Texture2D
	if tex == null:
		return
	var sprite := Sprite2D.new()
	sprite.texture = tex
	sprite.flip_h = bool(visual.get("flip_h", false))
	sprite.position = visual.get("body_offset", Vector2.ZERO)
	var scale_v := float(visual.get("body_scale", 1.0))
	sprite.scale = Vector2(scale_v, scale_v)
	root.add_child(sprite)

static func _wheel_visual(truck: Dictionary, index: int, count: int) -> Dictionary:
	if not truck.has("visual"):
		return {}
	var visual: Dictionary = truck["visual"]
	var path := ""
	if index == count - 1 and visual.has("wheel_front"):
		path = str(visual["wheel_front"])
	elif index == 0 and visual.has("wheel_back"):
		path = str(visual["wheel_back"])
	elif visual.has("wheel"):
		path = str(visual["wheel"])
	if path == "":
		return {}
	return {
		"path": path,
		"scale": float(visual.get("wheel_scale", 1.0)),
		"flip_h": bool(visual.get("flip_h", false)),
	}

## Передаёт настроенные в служебной сцене пределы подвески физическому колесу.
## Vector2.x — верхний Y центра колеса, Vector2.y — нижний Y центра колеса.
static func _apply_wheel_vertical_limits(wheel: Node2D, data: Dictionary, index: int) -> void:
	var limits: Variant = data.get("wheel_vertical_limits", [])
	if typeof(limits) != TYPE_ARRAY or index < 0 or index >= (limits as Array).size():
		return
	var axle_limits: Variant = (limits as Array)[index]
	if axle_limits is Vector2:
		var vertical := axle_limits as Vector2
		wheel.set_meta("suspension_upper_y", vertical.x)
		wheel.set_meta("suspension_lower_y", vertical.y)

static func _add_wheel(root: Node2D, pos: Vector2, visual := {}) -> Node2D:
	var wheel := Node2D.new()
	wheel.position = pos
	if visual.has("path"):
		var tex := load(str(visual["path"])) as Texture2D
		if tex != null:
			var sprite := Sprite2D.new()
			sprite.texture = tex
			sprite.flip_h = bool(visual.get("flip_h", false))
			var scale_v := float(visual.get("scale", 1.0))
			sprite.scale = Vector2(scale_v, scale_v)
			wheel.add_child(sprite)
	else:
		var tire := Polygon2D.new()
		tire.polygon = _TIRE
		tire.color = _TIRE_COLOR
		wheel.add_child(tire)
		var spoke := Polygon2D.new()
		spoke.polygon = _SPOKE
		spoke.color = _SPOKE_COLOR
		wheel.add_child(spoke)
	root.add_child(wheel)
	return wheel
