extends RefCounted
class_name Wheel
## Одно колесо raycast-подвески. Держит луч (RayCast2D) и визуал колеса (Node2D),
## плюс состояние контакта с землёй. Силу пружины/демпфера считает truck.gd (там
## известна нагрузка на ось), а здесь — только геометрия: сжатие и скорость сжатия.
##
## Геометрия (локально на шасси, +Y вниз):
##   attach_y ──● крепление (начало луча)
##              │  луч вниз, длина ray_length
##              ▼  на rest_length упирается в землю в покое
## current_length — фактическое расстояние от крепления до точки контакта.
## compression = rest_length − current_length  (>0 — сжато, пружина толкает вверх).

var ray: RayCast2D            # луч вниз от точки крепления
var visual: Node2D           # визуал колеса (двигаем по Y вслед за подвеской, крутим)
var is_drive: bool           # ведущее ли колесо (к нему прикладываем тягу)

var rest_length: float       # длина подвески в покое (крепление → земля), px
var radius: float            # радиус колеса, px (визуальная посадка центра над землёй)
var ray_length: float        # полная длина луча (rest + ход на отбой), px
var attach_y: float          # локальный Y точки крепления на шасси
var bump_stiffness: float    # жёсткость отбойника у полного сжатия

var grounded := false        # есть ли контакт с землёй в этом шаге
var was_grounded := false    # был ли контакт в прошлом шаге (для сброса демпфера)
var load_force := 0.0        # нормальная сила подвески в этом шаге (вес на колесе) — для лимита сцепления
var current_length := 0.0    # текущее расстояние крепление → контакт, px
var compression := 0.0       # сжатие = rest_length − current_length, px (>0 сжато)
var compress_rate := 0.0     # скорость сжатия, px/с (>0 — сжимается сейчас)
var contact := Vector2.ZERO  # точка контакта (глобально)
var normal := Vector2.UP     # нормаль земли в точке контакта (глобально)

var _prev_length := 0.0      # длина в прошлом шаге — для конечной разности скорости

func _init(ray_: RayCast2D, visual_: Node2D, rest_length_: float, radius_: float,
		ray_length_: float, attach_y_: float, is_drive_: bool, bump_stiffness_: float) -> void:
	ray = ray_
	visual = visual_
	rest_length = rest_length_
	radius = radius_
	ray_length = ray_length_
	attach_y = attach_y_
	is_drive = is_drive_
	bump_stiffness = bump_stiffness_
	_prev_length = rest_length

## Пересэмплировать землю под колесом и пересчитать сжатие/скорость сжатия.
func update(dt: float) -> void:
	ray.force_raycast_update()
	was_grounded = grounded
	if ray.is_colliding():
		contact = ray.get_collision_point()
		normal = ray.get_collision_normal()
		# Центр колеса не выходит выше верхнего упора (длина = radius) и ниже
		# полного отбоя (ray_length), даже при резком ударе или глубоком рельефе.
		current_length = clampf(
				ray.global_position.distance_to(contact), radius, ray_length)
		# При первом касании после полёта обнуляем разность, иначе демпфер даст скачок
		# (длина прыгает с полного отбоя на контактную) и колесо отскочит «как мячик».
		if not was_grounded:
			_prev_length = current_length
		compression = rest_length - current_length
		compress_rate = (_prev_length - current_length) / dt
		_prev_length = current_length
		grounded = true
	else:
		# В воздухе колесо свисает на полный ход (отбой), силы нет.
		grounded = false
		current_length = ray_length
		compression = 0.0
		compress_rate = 0.0
		_prev_length = ray_length

## Y визуала колеса в локальных координатах шасси: центр колеса на radius выше контакта.
func visual_y() -> float:
	return attach_y + current_length - radius

## Пружинно-демпферная подвеска для набора колёс одного тела. Жёсткость k и демпфер c
## считаются от нагрузки на колесо (k = m·ω², c = 2ζ·m·ω, ω = TAU·freq), у полного сжатия
## подключается отбойник. Общий код тягача и прицепа (см. truck.gd / trailer.gd).
static func apply_suspension(state: PhysicsDirectBodyState2D, wheels: Array,
		load_per_wheel: float, freq: float, damp: float) -> void:
	var omega := TAU * freq
	var k := load_per_wheel * omega * omega
	var c := 2.0 * damp * load_per_wheel * omega
	var origin := state.transform.origin
	var dt := state.step
	for w in wheels:
		var wheel := w as Wheel
		wheel.update(dt)
		if wheel.grounded:
			var max_compression: float = wheel.rest_length - wheel.radius
			var f: float = k * wheel.compression + c * wheel.compress_rate
			if wheel.compression > max_compression * 0.75:
				f += wheel.bump_stiffness * (wheel.compression - max_compression * 0.75)
			f = maxf(f, 0.0)
			wheel.load_force = f  # нормальная нагрузка → лимит сцепления (см. truck.gd)
			# Сила — вдоль НОРМАЛИ контакта (земля толкает перпендикулярно своей поверхности),
			# а не вдоль оси кузова: иначе остаточный дифферент кузова (ЦТ смещён назад) даёт
			# горизонтальную составляющую и машина «сползает» назад даже на ровной дороге.
			state.apply_force(wheel.normal * f, wheel.contact - origin)
		else:
			wheel.load_force = 0.0
