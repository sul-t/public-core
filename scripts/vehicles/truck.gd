extends RigidBody2D
class_name Truck
## Грузовик. Вид сбоку: едет вперёд (+X) и назад (−X), руля нет.
##
## ФИЗИКА (фаза 1): шасси — RigidBody2D, движение через силы. Подвеска — raycast:
## под каждым колесом луч вниз, при контакте прикладываем пружинно-демпферную силу в
## точке контакта. Момент от разнесённых колёс наклоняет/опрокидывает кузов сам собой.
## Все силы — в _integrate_forces (фикс. шаг физики), там же ведём камеру (синхронно с
## миром и параллаксом — иначе при разгоне дрожит.
##
## Контракт со сценой drive.gd (НЕ менять имена): limit_min_x/limit_max_x (границы
## дороги), ground_speed (знаковая скорость вдоль дороги — для HUD и прокрутки колёс),
## global_position (расстояние/прибытие).

# ── Шасси ──────────────────────────────────────────────────────────────────────
## Смещение центра масс (локально). Ниже/назад = устойчивее, тяжелее опрокинуть.
@export var com_offset: Vector2 = Vector2(-10, 10)
## Ручной момент инерции (0 — авто из формы коллизии). Больше = неохотнее вращается.
@export var inertia_override: float = 0.0

# ── Подвеска ───────────────────────────────────────────────────────────────────
@export_group("Подвеска")
## Длина подвески в покое (крепление → земля), px. Задаёт клиренс.
@export var suspension_rest_length: float = 40.0
## Собственная частота подвески, Гц. Грузовик мягкий: ~3–6.
@export var suspension_frequency_hz: float = 3.5
## Коэффициент демпфирования (0 — звенит, 1 — апериодично). Грузовик ~0.4–0.7.
@export var suspension_damping_ratio: float = 0.55
## Дополнительный ход на отбой (свес колеса в воздухе), px.
@export var suspension_max_travel: float = 16.0
## Жёсткость упора-отбойника (bump stop) у полного сжатия — гасит «пробой».
@export var bump_stop_stiffness: float = 6000.0

# ── Двигатель / ход ──────────────────────────────────────────────────────────────
@export_group("Двигатель")
## Привод: "rear" (задний) или "all" (полный). Отдельного переднего нет.
@export_enum("rear", "all") var drive_wheels: String = "rear"
## Тяга двигателя (суммарная сила на ведущие колёса), масса·px/с². 0 — взять из VehicleDB.
@export var motor_force: float = 0.0
## Максимальная скорость вперёд, px/с. 0 — взять из VehicleDB.
@export var max_speed: float = 0.0
## Доля max_speed для заднего хода.
@export var reverse_speed_ratio: float = 0.35
## Сопротивление качению как доля тяги (на максимуме скорости). Вместе с множителем
## покрытия (Surface.rolling) задаёт «потолок» скорости: где тяга = сопротивлению.
@export var rolling_resistance: float = 0.30
## Насколько вес сырья усиливает сопротивление качению. При грузе, равном массе
## машины, drag умножается на (1 + cargo_rolling_penalty).
@export var cargo_rolling_penalty: float = 0.65
## Сила рабочего тормоза как доля тяги двигателя (педаль тормоза + удержание в P). На
## полном нажатии превышает предел сцепления — поэтому реальное замедление упирается в grip.
@export var brake_strength: float = 2.2
## Коэффициент сцепления при торможении: Fmax_тормоза = brake_mu · grip(покрытие) · нагрузка.
## Задаёт тормозной путь по покрытию (асфальт ≈1g, лёд/снег — длинный юз).
@export var brake_mu: float = 1.0
## Момент управления в воздухе (выравнивание перед приземлением, не для сальто).
@export var air_control_torque: float = 9000.0

# ── Сцепление / пробуксовка ───────────────────────────────────────────────────
@export_group("Сцепление")
## Множитель предельного сцепления: Fmax = traction_mu · grip · (нагрузка на вед. ось).
## Больше — труднее сорвать в букс (на асфальте держит увереннее).
@export var traction_mu: float = 1.1
## Жёсткость сцепления по проскальзыванию (сила на 1 px/с slip, до предела Fmax).
## Больше — колесо «залипает» к дороге при меньшем проскальзывании (резче асфальт).
@export var slip_stiffness: float = 140.0
## Эфф. инерция вращения ведущей оси (в линейных единицах массы). Больше — колесо
## раскручивается/тормозится медленнее. Держим slip_stiffness·dt < drive_inertia (устойчивость).
@export var drive_inertia: float = 3.0
## Ограничение скорости поверхности ведущего колеса (px/с) — чтоб букс не уходил в бесконечность.
@export var max_wheel_slip_speed: float = 2000.0
## Скорость «схватывания» (px/с²): как быстро раскрученное колесо синхронизируется с дорогой,
## когда сцепление снова держит (напр. при съезде со льда). Большое — сцепление возвращается сразу.
@export var grip_catch_rate: float = 9000.0
## Порог проскальзывания (px/с), с которого летит пыль/брызги из-под колёс.
@export var slip_dust_threshold: float = 90.0
## Насколько сильный букс блокирует автоматическое переключение. 1.0 = с порога дыма,
## больше = даём лёгкой пробуксовке жить, но не щёлкаем передачи при раскрутке колёс.
@export var shift_slip_lock_factor: float = 1.25
## Снижение полезного сцепления под тяжёлым грузом. Инерция растёт полностью, а шины
## не превращают вес сырья в такой же линейный прирост тяги.
@export var cargo_slip_penalty: float = 0.35
## На грунте тяжёлые колёса сильнее проваливаются и буксуют.
@export var mud_cargo_slip_multiplier: float = 1.7

# ── Камера / границы ─────────────────────────────────────────────────────────────
@export_group("Камера")
## Плавность слежения камеры (больше — быстрее догоняет).
@export var camera_smoothing: float = 5.0
## Упреждение камеры по скорости (сек): смотрим туда, куда едем.
@export var camera_lookahead: float = 0.25

## Границы движения по X (старт/финиш маршрута). По умолчанию — без ограничений.
@export var limit_min_x: float = -1000000000.0
@export var limit_max_x: float = 1000000000.0

## Отладочная визуализация: лучи/контакты подвески, ЦТ, вектор скорости.
@export var debug_draw: bool = false

## Текущая скорость вдоль дороги (со знаком, + вперёд) — для HUD и прокрутки колёс.
var ground_speed: float = 0.0

## Скорость поверхности ведущего колеса (px/с, ω·R). При буксе растёт быстрее ground_speed
## (slip), от неё крутится визуал ведущих колёс. Состояние оси — копим между шагами.
var drive_wheel_speed: float = 0.0
## Текущее проскальзывание ведущей оси и покрытие под ним — для визуала/пыли.
var _drive_slip: float = 0.0
var _current_surf: int = Surface.Type.ASPHALT
## Колёса заблокированы тормозом (юз): запрос тормоза превысил сцепление — колёса
## перестают вращаться и машина скользит. Для визуала (стоп вращения) и дыма юза.
var _braking_lock: bool = false
## Был ли грузовик полностью в воздухе в прошлый шаг — для звука удара при приземлении.
var _was_airborne: bool = false

# ── Коробка передач / двигатель (загружается из VehicleDB в _ready) ─────────────
var _gears: Array = [1.0]
var _reverse_ratio: float = 1.2
var idle_rpm: float = 800.0
var max_rpm: float = 6000.0
var shift_up_rpm: float = 5200.0
var shift_down_rpm: float = 2400.0
var _peak_rpm_frac: float = 0.6
## Режимы селектора коробки (как у автомата): P — паркинг (стоит на тормозе, тяги нет),
## R — задний ход, 1 — только 1-я передача, 2 — только 2-я, D — авто-переключение.
## Ставит UI-селектор (DriveControls). Направление хода задаёт режим, не педали.
enum DriveMode { PARK, REVERSE, GEAR1, GEAR2, DRIVE }
var drive_mode: int = DriveMode.DRIVE
## Текущая передача (0 = 1-я), реверс, обороты — читает HUD-тахометр (drive.gd).
var gear: int = 0
var reversing: bool = false
var engine_rpm: float = 800.0

## Расход топлива (единиц/с при полной нагрузке) — из VehicleDB.
var fuel_burn: float = 2.0

## Масса груза на борту (выставляется cargo.gd каждый физ-шаг). Идёт в нагрузку на ось,
## чтобы жёсткость подвески пересчитывалась от фактического веса и не было «пробоя».
var extra_load: float = 0.0
## Масса сырья в прицепе. Прицеп сам добавляет физическую инерцию; это значение
## нужно тягачу для весового сопротивления и пробуксовки.
var towed_load: float = 0.0

## Сэмплер покрытия: Callable(x: float) -> int (Surface.Type) под точкой x. Выставляет
## drive.gd. Если не задан — везде асфальт (база).
var surface_at: Callable

## Физические колёса (luч + визуал + состояние). Строятся в _ready из VehicleDB.
var _wheels: Array[Wheel] = []
## Эмиттеры пыли/брызг/дыма под колёсами (параллельно _drive_dust_wheels). Строятся под
## ВСЕ колёса (юз под тормозом — на любом колесе; букс — только под ведущими).
var _drive_dust: Array[CPUParticles2D] = []
var _drive_dust_wheels: Array[Wheel] = []
var _max_reverse_speed: float = 0.0
## Граница «перед/зад» по X колёс — для перетегирования ведущих при смене привода.
var _wheel_mid_x: float = 0.0

@onready var camera: Camera2D = $Camera2D

func _ready() -> void:
	# Шасси сталкивается не только с дорогой, но и с физическим грузом в собственном кузове.
	# Без LAYER_CARGO восстановленные при смене сцены куски проходили сквозь пол и терялись.
	collision_layer = VehicleDB.LAYER_CHASSIS
	collision_mask = VehicleDB.LAYER_TERRAIN | VehicleDB.LAYER_CARGO
	center_of_mass_mode = RigidBody2D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = com_offset
	if inertia_override > 0.0:
		inertia = inertia_override

	# Визуал тягача/машины + коллизия шасси. Прицеп (если есть) — отдельное физ-тело
	# (trailer.gd), поэтому здесь его НЕ рисуем (пустой trailer_id).
	var visual_wheels := VehicleDB.build_vehicle(self, GameState.selected_truck, "")
	VehicleDB.build_chassis_collision(self, GameState.selected_truck)

	# Ходовые параметры из VehicleDB (если не заданы вручную).
	var data: Dictionary = GameState.effective_truck(GameState.selected_truck)
	# Масса per-truck (перекрывает дефолт из truck.tscn): тяжёлый самосвал инертнее лёгкой
	# ГАЗели. motor_force, нагрузка подвески, grip и тормоз масштабируются массой, поэтому
	# базовый разгон сохраняется — меняются инерция, склонность к опрокидыванию и работа с грузом.
	mass = float(data.get("mass", mass))
	# Подвеска per-truck (override полей поверх @export-дефолтов, как gearbox).
	_apply_suspension_override(data.get("suspension", {}))
	if max_speed <= 0.0:
		max_speed = data["max_speed"]
	if motor_force <= 0.0:
		motor_force = mass * float(data["acceleration"])
	_max_reverse_speed = max_speed * reverse_speed_ratio

	# Коробка передач из VehicleDB.
	var gb := VehicleDB.get_gearbox(GameState.selected_truck)
	_gears = gb["gears"]
	_reverse_ratio = gb["reverse_ratio"]
	idle_rpm = gb["idle_rpm"]
	max_rpm = gb["max_rpm"]
	shift_up_rpm = gb["shift_up_rpm"]
	shift_down_rpm = gb["shift_down_rpm"]
	_peak_rpm_frac = gb["peak_rpm_frac"]
	engine_rpm = idle_rpm

	fuel_burn = float(data.get("fuel_burn", 2.0))
	GameState.ensure_fuel()

	_build_wheels(visual_wheels)

	camera.global_position = global_position

## Ставит шасси сразу в расчётное положение покоя подвески на заданном профиле дороги.
## Это убирает заметное падение первого кадра при создании сцены поездки.
func place_on_surface(center_x: float, surface_at: Callable) -> void:
	if _wheels.is_empty() or not surface_at.is_valid():
		global_position.x = center_x
		return
	var min_x := INF
	var max_x := -INF
	for wheel in _wheels:
		min_x = minf(min_x, wheel.ray.position.x)
		max_x = maxf(max_x, wheel.ray.position.x)
	var left_y := float(surface_at.call(center_x + min_x))
	var right_y := float(surface_at.call(center_x + max_x))
	global_rotation = atan2(right_y - left_y, maxf(max_x - min_x, 0.001))
	global_position.x = center_x
	var compression := _spawn_suspension_compression()
	var root_y := 0.0
	for wheel in _wheels:
		var local_contact := Vector2(
			wheel.ray.position.x,
			wheel.attach_y + wheel.rest_length - compression
		)
		var rotated_contact := local_contact.rotated(global_rotation)
		var contact_x := center_x + rotated_contact.x
		root_y += float(surface_at.call(contact_x)) - rotated_contact.y
	global_position.y = root_y / float(_wheels.size())
	camera.global_position = global_position

func _spawn_suspension_compression() -> float:
	var gravity := float(ProjectSettings.get_setting("physics/2d/default_gravity", 980.0))
	var omega := TAU * maxf(suspension_frequency_hz, 0.001)
	return gravity * gravity_scale / (omega * omega)

## Применяет per-truck override подвески (только заданные поля; остальное — @export-дефолты).
## Источник — VehicleDB.TRUCKS[id]["suspension"] (см. _ready). Вызывать ДО _build_wheels.
func _apply_suspension_override(susp: Dictionary) -> void:
	if susp.has("rest_length"):
		suspension_rest_length = float(susp["rest_length"])
	if susp.has("frequency_hz"):
		suspension_frequency_hz = float(susp["frequency_hz"])
	if susp.has("damping_ratio"):
		suspension_damping_ratio = float(susp["damping_ratio"])
	if susp.has("max_travel"):
		suspension_max_travel = float(susp["max_travel"])
	if susp.has("bump_stop"):
		bump_stop_stiffness = float(susp["bump_stop"])

## Создаёт по лучу-подвеске на каждое визуальное колесо. Привод выбираем по X колеса.
func _build_wheels(visual_wheels: Array[Node2D]) -> void:
	if visual_wheels.is_empty():
		return
	# Граница «перед/зад» по X колёс (кабина спереди = +X).
	var min_x := visual_wheels[0].position.x
	var max_x := min_x
	for w in visual_wheels:
		min_x = minf(min_x, w.position.x)
		max_x = maxf(max_x, w.position.x)
	var mid_x := (min_x + max_x) * 0.5
	_wheel_mid_x = mid_x

	for vw in visual_wheels:
		var is_drive := _is_drive_wheel(vw.position.x, mid_x)
		# Каждая ось может иметь собственную высоту покоя и пределы, выставленные в
		# VehicleDB. Без метаданных сохраняется прежняя геометрия подвески.
		var default_attach_y := vw.position.y - (suspension_rest_length - VehicleDB.WHEEL_R)
		var attach_y := float(vw.get_meta("suspension_upper_y", default_attach_y))
		var lower_y := float(vw.get_meta(
				"suspension_lower_y", vw.position.y + suspension_max_travel))
		var wheel_rest_length := vw.position.y - attach_y + VehicleDB.WHEEL_R
		var ray_length := maxf(
				lower_y - attach_y + VehicleDB.WHEEL_R, wheel_rest_length)
		var ray := RayCast2D.new()
		ray.position = Vector2(vw.position.x, attach_y)
		ray.target_position = Vector2(0.0, ray_length)
		ray.collision_mask = VehicleDB.LAYER_TERRAIN  # только террейн, не груз/себя
		ray.enabled = true
		add_child(ray)
		var wheel := Wheel.new(ray, vw, wheel_rest_length, VehicleDB.WHEEL_R,
				ray_length, attach_y, is_drive, bump_stop_stiffness)
		_wheels.append(wheel)
		# Эмиттер под каждым колесом (юз — на всех; букс — только под ведущими, см. _update_dust).
		_build_dust(vw.position, wheel)

## Эмиттер пыли/брызг из-под ведущего колеса (programmer-art): включается при буксе на
## рыхлом покрытии (снег/грязь/песок). Летит назад-вверх из точки контакта.
func _build_dust(wheel_position: Vector2, wheel: Wheel) -> void:
	var p := CPUParticles2D.new()
	p.position = wheel_position + Vector2(0.0, VehicleDB.WHEEL_R)
	p.emitting = false
	p.amount = 16
	p.lifetime = 0.5
	p.local_coords = false  # частицы остаются в мире, а не висят на колесе
	p.direction = Vector2(-1, -0.7)  # назад и вверх (локально «назад» = −X)
	p.spread = 30.0
	p.initial_velocity_min = 120.0
	p.initial_velocity_max = 260.0
	p.gravity = Vector2(0, 700)
	p.scale_amount_min = 2.0
	p.scale_amount_max = 4.5
	p.damping_min = 60.0
	p.damping_max = 120.0
	add_child(p)
	_drive_dust.append(p)
	_drive_dust_wheels.append(wheel)

func _is_drive_wheel(x: float, mid_x: float) -> bool:
	match drive_wheels:
		"all":
			return true
		_:  # "rear"
			return x <= mid_x

## Смена типа привода в рантайме ("rear"/"all") — перетегирует ведущие колёса
## (вызывает UI-кнопка из DriveControls). Дальше тяга/букс автоматически идут на новый набор.
func set_drive_type(type: String) -> void:
	drive_wheels = type
	for w in _wheels:
		w.is_drive = _is_drive_wheel(w.ray.position.x, _wheel_mid_x)

func _integrate_forces(state: PhysicsDirectBodyState2D) -> void:
	var dt := state.step
	var forward := state.transform.x.normalized()    # глобальный «вперёд» (+X локально)

	ground_speed = state.linear_velocity.dot(forward)
	_braking_lock = false  # выставит _apply_brake, если тормоз сорвал колёса в юз

	# Нагрузка на колесо: масса шасси + груз делится на все колёса. От неё зависят
	# жёсткость k и демпфер c (внутри apply_suspension) — иначе гружёная машина пробьёт.
	var n := float(_wheels.size())
	var load_per_wheel := (mass + extra_load) / maxf(n, 1.0)
	Wheel.apply_suspension(state, _wheels, load_per_wheel, suspension_frequency_hz,
			suspension_damping_ratio)

	var grounded := 0
	var drive_grounded := 0
	for w in _wheels:
		if w.grounded:
			grounded += 1
			if w.is_drive:
				drive_grounded += 1

	# Звук удара при приземлении (полностью в воздухе → снова коснулись земли).
	if grounded > 0 and _was_airborne:
		Sfx.play("thump")
	_was_airborne = grounded == 0

	# Педали: газ и тормоз (0..1). Направление хода задаёт селектор передач (drive_mode),
	# а не педали: → / D / W — газ, ← / A / S / ↓ — тормоз.
	var gas := Input.get_action_strength("accelerate")
	var brake_in := Input.get_action_strength("brake")

	if grounded > 0:
		_apply_drive(state, forward, gas, brake_in, drive_grounded)
	else:
		# Полностью в воздухе: тяги нет, скорость колеса плавно сводим к скорости машины
		# (без рывка при приземлении), плюс лёгкое управление наклоном по направлению режима.
		drive_wheel_speed = lerpf(drive_wheel_speed, ground_speed, clampf(dt * 8.0, 0.0, 1.0))
		_drive_slip = 0.0
		_decay_rpm(dt)
		var air := gas * _mode_dir()
		if absf(air) > 0.01:
			state.apply_torque(air * air_control_torque)

	_clamp_to_road(state)
	_update_visuals(dt)
	_update_camera(state, dt)
	if debug_draw:
		queue_redraw()

## Тяга через ПРОБУКСОВКУ, но приложенная ЦЕНТРАЛЬНОЙ силой (через ЦТ, без момента —
## иначе большой момент задрал бы нос: вилли/складывание тягача; наклон по рельефу
## остаётся за подвеской). Модель проскальзывания ведущей оси:
##   • двигатель толкает колесо силой F_drive = throttle·motor_force (БЕЗ grip);
##   • сцепление ограничено Fmax = traction_mu·grip·(нормальная нагрузка вед. колёс);
##   • slip = (скорость колеса − скорость машины); тяга на машину
##     F_traction = clamp(slip_stiffness·slip, −Fmax, +Fmax) — в пределе держит, сверх —
##     колесо срывается в букс (slip растёт, тяга упёрлась в Fmax → вялый разгон).
##   • F_drive даёт двигатель через коробку передач (_engine_force), без grip.
## Колесо — отдельное состояние drive_wheel_speed (ω·R), копится между шагами.
func _apply_drive(state: PhysicsDirectBodyState2D, forward: Vector2,
		gas: float, brake_in: float, drive_grounded: int) -> void:
	var dt := state.step
	var speed_frac := clampf(absf(ground_speed) / max_speed, 0.0, 1.0)
	# Покрытие под ВЕДУЩЕЙ осью (а не под центром кузова) — для сопротивления качению и дыма.
	var surf := _drive_axle_surface()
	_current_surf = surf

	# Сопротивление качению против движения (доля тяги · множитель покрытия · скорость).
	# Действует на ЛЮБОЙ скорости и гасит её ДО ПОЛНОГО НУЛЯ: на малой скорости силу режем
	# «до остановки за шаг» (как тормоз) — иначе ниже порога машина бесконечно катилась бы
	# по инерции (статического трения нет). minf со «стоп-силой» не даёт перелёта через ноль,
	# поэтому у нуля нет дрожи (силу не нужно отключать порогом).
	if absf(ground_speed) > 0.01:
		var drag := motor_force * rolling_resistance * Surface.rolling(surf) * (0.1 + 0.9 * speed_frac)
		drag *= 1.0 + cargo_rolling_penalty * _cargo_load_ratio()
		var stop := absf(ground_speed) * (mass + extra_load + towed_load) / maxf(dt, 0.0001)
		drag = minf(drag, stop)
		state.apply_central_force(-forward * signf(ground_speed) * drag)

	# Тормоз: педаль + постоянное удержание в режиме P (паркинг). Покрытие задаёт тормозной путь.
	var brake_amount := brake_in
	if drive_mode == DriveMode.PARK:
		brake_amount = 1.0
	_apply_brake(state, forward, brake_amount)

	if drive_grounded <= 0:
		# Ведущие колёса в воздухе — тяги нет, скорость колеса плавно сводим к скорости
		# машины (чтобы при приземлении не было резкого рывка из накопленного букса).
		drive_wheel_speed = lerpf(drive_wheel_speed, ground_speed, clampf(dt * 8.0, 0.0, 1.0))
		_drive_slip = 0.0
		_decay_rpm(dt)
		return

	# Сила двигателя через коробку передач: момент(обороты)·передача (БЕЗ grip — он в Fmax).
	# Верхняя/нижняя границы оборотов режут момент (power band), отсечка — на max_rpm.
	var f_drive := _engine_force(gas, dt)

	# Предел сцепления = Σ(grip покрытия ПОД КОЛЕСОМ · нагрузка) по ведущим колёсам на земле,
	# поэтому колесо теряет сцепление именно там, где стоит (на скользком пятне), а не по центру.
	var f_max := 0.0
	for w in _wheels:
		if w.is_drive and w.grounded:
			f_max += Surface.grip(_surface_type_at(w.contact.x)) * w.load_force
	# extra_load уже увеличил нормальную силу подвески. Убираем его линейный бонус к Fmax:
	# груз сохраняет полную физическую инерцию, но не делает шины пропорционально цепче.
	# Затем добавляем умеренную потерю сцепления от общей массы сырья; на грязи она сильнее.
	f_max *= traction_mu * _cargo_traction_factor(surf)

	# Проскальзывание и сила сцепления (упирается в предел → букс).
	_drive_slip = drive_wheel_speed - ground_speed
	var f_traction := clampf(slip_stiffness * _drive_slip, -f_max, f_max)

	if absf(f_drive) <= f_max:
		# Сцепление переваривает момент двигателя — колесо ДЕРЖИТ. Быстро сводим скорость
		# колеса к равновесному проскальзыванию (момент как раз передаётся), не таща за собой
		# накопленный на льду букс — поэтому при съезде со льда сцепление возвращается сразу.
		var target := ground_speed + f_drive / slip_stiffness
		drive_wheel_speed = move_toward(drive_wheel_speed, target, grip_catch_rate * dt)
		_drive_slip = drive_wheel_speed - ground_speed
		f_traction = clampf(slip_stiffness * _drive_slip, -f_max, f_max)
	else:
		# Момент превышает сцепление — колесо СРЫВАЕТСЯ в букс (раскручивается свободно).
		drive_wheel_speed += (f_drive - f_traction) / drive_inertia * dt
		drive_wheel_speed = clampf(drive_wheel_speed, -max_wheel_slip_speed, max_wheel_slip_speed)

	# Тяга на машину — центральной силой (устойчиво, без вилли).
	state.apply_central_force(forward * f_traction)

## Отношение фактической массы сырья (в кузове и прицепе) к массе тягача. Cargo обновляет
## значения по реально оставшимся на борту кускам, поэтому выпавший груз сразу облегчает ход.
func _cargo_load_ratio() -> float:
	return maxf(extra_load + towed_load, 0.0) / maxf(mass, 0.001)

## Множитель доступного сцепления под грузом. Первая часть отменяет искусственный линейный
## прирост Fmax от настройки грузовой подвески; вторая заставляет тяжёлую машину заметнее
## буксовать, особенно когда колёса проваливаются в грязь.
func _cargo_traction_factor(surf: int) -> float:
	var suspension_load_factor := mass / maxf(mass + extra_load, 0.001)
	var surface_factor := mud_cargo_slip_multiplier if surf == Surface.Type.MUD else 1.0
	var load_penalty := 1.0 + cargo_slip_penalty * _cargo_load_ratio() * surface_factor
	return suspension_load_factor / load_penalty

## Сила двигателя на ведущую ось через коробку передач. Направление хода и выбор передачи
## задаёт режим селектора (drive_mode: P/R/1/2/D); газ (0..1) — это величина. Обороты двигателя
## берём от скорости ведущих колёс: на льду/грязи колёса буксуют → тахометр и звук растут.
## Автомат при этом переключается отдельно по дорожной скорости и блокируется на сильном буксе.
func _engine_force(gas: float, dt: float) -> float:
	var top_ratio: float = _gears[_gears.size() - 1]
	var redline_base := max_speed * top_ratio  # скорость, где верхняя передача на отсечке

	reversing = drive_mode == DriveMode.REVERSE
	# Передача по режиму: 1/2 — фиксируем, D — авто; в P/R конкретная передача не важна.
	match drive_mode:
		DriveMode.GEAR1:
			gear = 0
		DriveMode.GEAR2:
			gear = mini(1, _gears.size() - 1)
		DriveMode.DRIVE:
			_auto_shift(redline_base)

	var ratio: float = _reverse_ratio if reversing else _gears[gear]

	var wheel_rev := _wheel_rev(ratio, redline_base)
	engine_rpm = lerpf(engine_rpm, lerpf(idle_rpm, max_rpm, clampf(wheel_rev, 0.0, 1.0)),
			clampf(dt * 18.0, 0.0, 1.0))

	# Пустой бак — двигатель заглох; паркинг (P) — двигатель не толкает (стоит на тормозе).
	if GameState.fuel <= 0.0:
		engine_rpm = idle_rpm
		return 0.0
	if drive_mode == DriveMode.PARK or gas <= 0.01:
		return 0.0

	var tq := _torque_factor(engine_rpm)
	if wheel_rev >= 1.0:
		tq = 0.0  # отсечка по оборотам
	var dir := -1.0 if reversing else 1.0
	var f := dir * gas * motor_force * tq * ratio
	_burn_fuel(f, dt)
	return f

## Авто-переключение (режим D) с гистерезисом по оборотам от скорости МАШИНЫ, а не от
## раскрученного буксующего колеса. При сильном буксе передачу держим: тахометр растёт,
## но автомат не воспринимает это как повод щёлкать вверх.
func _auto_shift(redline_base: float) -> void:
	if _shift_locked_by_slip():
		return
	var road_rev: float = absf(ground_speed) * _gears[gear] / redline_base
	var road_rpm := lerpf(idle_rpm, max_rpm, clampf(road_rev, 0.0, 1.0))
	if road_rpm > shift_up_rpm and gear < _gears.size() - 1:
		gear += 1
	elif road_rpm < shift_down_rpm and gear > 0:
		gear -= 1

## Нормированные обороты от ведущих колёс на текущей передаче: 1.0 = отсечка.
func _wheel_rev(ratio: float, redline_base: float) -> float:
	return absf(drive_wheel_speed) * ratio / maxf(redline_base, 1.0)

## На заметной пробуксовке держим текущую передачу. Проверяем именно разницу между
## скоростью ведущих колёс и скоростью машины, чтобы льду/грязи было позволено раскручивать
## двигатель без искусственного апшифта.
func _shift_locked_by_slip() -> bool:
	return absf(drive_wheel_speed - ground_speed) > slip_dust_threshold * shift_slip_lock_factor

## Тормоз центральной силой против движения, ОГРАНИЧЕННОЙ сцеплением с покрытием (как тяга):
##   Fmax = brake_mu · grip(покрытие) · (нормальная нагрузка стоящих на земле колёс).
## Поэтому тормозной путь зависит от дороги — на асфальте короткий, на льду/снегу длинный юз.
## Нажатие brake_strength превышает Fmax → на полном тормозе упираемся ровно в сцепление; на
## малой скорости силу режем «до остановки за шаг» (без рывка через ноль) — это и плавный стоп,
## и тихое удержание на пологом склоне (на скользком крутом машину всё равно сносит — реалистично).
func _apply_brake(state: PhysicsDirectBodyState2D, forward: Vector2, amount: float) -> void:
	if amount <= 0.01:
		return
	var v := ground_speed
	# Предел тормоза = Σ(grip покрытия ПОД КОЛЕСОМ · нагрузка) по всем колёсам на земле
	# (тормозят все колёса) — тормозной путь зависит от того, на чём реально стоят колёса.
	var f_max := 0.0
	for w in _wheels:
		if w.grounded:
			f_max += Surface.grip(_surface_type_at(w.contact.x)) * w.load_force
	if f_max <= 0.0:
		return
	f_max *= brake_mu
	var stop_force := absf(v) * (mass + extra_load) / maxf(state.step, 0.0001)  # гасит v за один шаг
	var demand := motor_force * brake_strength * amount           # сколько тормоза просит педаль
	var f := minf(demand, f_max)                                  # запрос, обрезанный сцеплением
	f = minf(f, stop_force)                                       # не «перелетаем» через ноль
	state.apply_central_force(-forward * signf(v) * f)
	# Юз: запрос тормоза превысил сцепление на заметной скорости → колёса блокируются и
	# машина скользит (тормозной путь уже растянут f_max). Визуал/дым берут это из флага.
	_braking_lock = absf(v) > 20.0 and demand > f_max

## Направление хода по режиму коробки: вперёд (+1), реверс (−1), паркинг (0).
func _mode_dir() -> float:
	match drive_mode:
		DriveMode.REVERSE:
			return -1.0
		DriveMode.PARK:
			return 0.0
		_:
			return 1.0

## Расход топлива: холостой минимум + доля от нагрузки двигателя (|F_drive|/motor_force),
## поэтому газ/обороты/подъёмы (большой F_drive) жгут больше. Убывает GameState.fuel.
func _burn_fuel(f_drive: float, dt: float) -> void:
	var load := 0.1 + 0.9 * clampf(absf(f_drive) / maxf(motor_force, 1.0), 0.0, 1.0)
	GameState.fuel = maxf(GameState.fuel - fuel_burn * load * dt, 0.0)

## Кривая момента по оборотам (power band): пик у _peak_rpm_frac, мягкое падение к ХХ и к
## отсечке (на верхах чуть сильнее). Плоская — тяга остаётся солидной во всём диапазоне, чтобы
## коробка не «теряла» силу между передачами и тянула в гору. Нормирована к 1.0 на пике.
func _torque_factor(rpm: float) -> float:
	var f := clampf((rpm - idle_rpm) / (max_rpm - idle_rpm), 0.0, 1.0)
	var d := f - _peak_rpm_frac
	var a := 0.7 if d < 0.0 else 1.4
	return clampf(1.0 - a * d * d, 0.62, 1.0)

## Обороты к холостым (в воздухе / без контакта ведущих колёс).
func _decay_rpm(dt: float) -> void:
	engine_rpm = lerpf(engine_rpm, idle_rpm, clampf(dt * 3.0, 0.0, 1.0))

## Метка режима/передачи для HUD: «P» паркинг, «R» реверс, «D:номер» для автомата.
func gear_label() -> String:
	match drive_mode:
		DriveMode.PARK:
			return "P"
		DriveMode.REVERSE:
			return "R"
		DriveMode.DRIVE:
			return "D:%d" % (gear + 1)
		_:
			return str(gear + 1)

## Тип покрытия под точкой x (через сэмплер из drive.gd) или асфальт по умолчанию.
func _surface_type_at(x: float) -> int:
	if surface_at.is_valid():
		return surface_at.call(x)
	return Surface.Type.ASPHALT

## Покрытие под ведущей осью (под первым стоящим на земле ведущим колесом) — для
## сопротивления качению и дыма. Тяга/тормоз считают сцепление пер-колёсно.
func _drive_axle_surface() -> int:
	for w in _wheels:
		if w.is_drive and w.grounded:
			return _surface_type_at(w.contact.x)
	return _surface_type_at(global_position.x)

## Не даём выехать за гараж (старт) и за точку назначения (финиш).
func _clamp_to_road(state: PhysicsDirectBodyState2D) -> void:
	var origin := state.transform.origin
	var clamped_x := clampf(origin.x, limit_min_x, limit_max_x)
	if clamped_x != origin.x:
		var xf := state.transform
		xf.origin.x = clamped_x
		state.transform = xf
		var lv := state.linear_velocity
		lv.x = 0.0
		state.linear_velocity = lv

## Колёса ездят по Y вслед за подвеской и крутятся по своей скорости: ведущие — по
## drive_wheel_speed (при буксе вертятся быстрее реального хода), остальные — по ground_speed.
func _update_visuals(dt: float) -> void:
	for w in _wheels:
		w.visual.position.y = w.visual_y()
		if _braking_lock:
			continue  # колёса заблокированы тормозом — не вращаются (юз)
		var v := drive_wheel_speed if w.is_drive else ground_speed
		w.visual.rotation += v * dt / VehicleDB.WHEEL_R
	_update_dust()

## Пыль/брызги/дым из-под ведущих колёс: при буксе на рыхлом покрытии (снег/грязь/песок)
## ИЛИ при юзе под тормозом (блокировка колёс) на любом покрытии. На рыхлом — цвет покрытия,
## на твёрдом юзе (асфальт/лёд) — серый дым шин.
func _update_dust() -> void:
	var loose := _current_surf == Surface.Type.MUD \
			or _current_surf == Surface.Type.SAND or _current_surf == Surface.Type.SNOW
	var spinning := absf(_drive_slip) > slip_dust_threshold
	for i in _drive_dust.size():
		var p := _drive_dust[i]
		var w := _drive_dust_wheels[i]
		var on := w.grounded and ((spinning and loose and w.is_drive) or _braking_lock)
		if on:
			if loose:
				p.color = Surface.color(_current_surf).lightened(0.15)
			else:
				p.color = Color(0.7, 0.7, 0.72, 0.8)  # дым шин на твёрдом покрытии
			p.position.y = w.visual_y() + VehicleDB.WHEEL_R
		p.emitting = on

## Камера: top_level, ведём сами в физ-такте (а не position_smoothing — иначе дрожит).
## Цель — позиция + упреждение по скорости (смотрим туда, куда едем).
func _update_camera(state: PhysicsDirectBodyState2D, dt: float) -> void:
	var target := state.transform.origin + state.linear_velocity * camera_lookahead
	var follow := 1.0 - exp(-camera_smoothing * dt)
	camera.global_position = camera.global_position.lerp(target, follow)

func _draw() -> void:
	if not _wheels.is_empty():
		for w in _wheels:
			var a := to_local(Vector2(w.ray.global_position))
			var col := Color.LIME if w.grounded else Color.GRAY
			draw_line(a, a + Vector2(0, w.current_length), col, 2.0)
			if w.grounded:
				draw_circle(to_local(w.contact), 4.0, Color.RED)
	# Центр масс и вектор скорости.
	draw_circle(center_of_mass, 4.0, Color.YELLOW)
	draw_line(Vector2.ZERO, to_local(global_position + linear_velocity * 0.1), Color.CYAN, 2.0)
