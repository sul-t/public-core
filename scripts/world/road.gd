@tool
extends Node2D
class_name Road
## Рисуемая в редакторе дорога ОДНОГО маршрута. Профиль высоты задаётся кривой дочернего
## Path2D "RoadProfile" — двигаешь точки в редакторе → меняешь рельеф, и полотно/насыпь/обочина
## перестраиваются ЖИВО (@tool). Та же графика строится в игре, плюс коллизия (StaticBody2D),
## так что в редакторе видно ровно то, по чему поедешь. drive.gd берёт отсюда высоту/покрытие
## для подвески и сетевого конвоя.
##
## Профиль в координатах ребра (x: 0..длина). Оба направления используют его в одной
## ориентации, без зеркалирования, поэтому рисуем дорогу один раз — она же работает в обе стороны.

## Базовое покрытие дороги (asphalt/mud/snow/sand) — цвет полотна и сцепление (см. Surface).
@export var surface: String = "asphalt"
## Спрайт земли (трава сверху + грунт): если задан, дорога рисуется этой текстурой
## (лента травы/грунта по профилю + сплошной тёмный грунт вглубь) вместо программерского
## среза/полотна. Верх травы совмещается с линией дороги. См. TEX_* ниже.
@export var ground_texture: Texture2D:
	set(v):
		ground_texture = v
		_rebuild()
## Перестроить графику вручную (если авто-обновление в редакторе не сработало) — нажми галочку.
@export var rebuild: bool = false:
	set(v):
		rebuild = false
		_rebuild()

# Вид — те же константы, что в drive.gd, чтобы авторская дорога и процедурная выглядели одинаково.
const GROUND_PAD := 300.0
const ROAD_BAND_W := 40.0
const TOPSOIL_W := 150.0
const GROUND_DIRT_TOP := Color(0.19, 0.16, 0.13)
const GROUND_DIRT_DEEP := Color(0.12, 0.10, 0.09)
const GROUND_RIM := Color(0.08, 0.06, 0.05)
const ROAD_SHOULDER := Color(0.74, 0.62, 0.41)

# Разметка спрайта земли (sprites/environment/ground/grass_dirt_ribbon.png, 1028×769): небо сверху, трава 516..571, грунт
# 572..769. Берём ленту от верха травы (совмещается с линией дороги) до низа спрайта (1:1 по Y).
const TEX_GRASS_TOP := 520.0  ## px: верх травы в спрайте = линия поверхности (ниже неба ~515)
const TEX_BOTTOM := 769.0     ## px: низ спрайта
const GROUND_DEEP := Color(0.157, 0.106, 0.075)  ## цвет низа грунта — сплошная заливка вглубь

var _xs := PackedFloat32Array()  # x точек профиля (по возрастанию)
var _ys := PackedFloat32Array()  # высоты точек профиля
var _built: Node2D               # контейнер сгенерированной графики (без owner — не сохраняется)
var _body: StaticBody2D          # коллизия (только в игре)
var _last_hash := 0.0

func _ready() -> void:
	_rebuild()
	if not Engine.is_editor_hint():
		_build_collision()

func _process(_d: float) -> void:
	# В редакторе перетаскивание точек кривой не шлёт сигнал — опрашиваем хеш и перестраиваем.
	if Engine.is_editor_hint():
		var h := _profile_hash()
		if not is_equal_approx(h, _last_hash):
			_last_hash = h
			_rebuild()

# ── публичные сэмплеры (для drive.gd) ───────────────────────────────────────────
## Высота полотна в КАНОНИЧЕСКОЙ координате x (кусочно-линейно между точками профиля).
func height_at(x: float) -> float:
	var n := _xs.size()
	if n == 0:
		return 120.0
	if x <= _xs[0]:
		return _ys[0]
	if x >= _xs[n - 1]:
		return _ys[n - 1]
	var lo := 0
	var hi := n - 1
	while hi - lo > 1:
		var mid := (lo + hi) >> 1
		if _xs[mid] <= x:
			lo = mid
		else:
			hi = mid
	var t := (x - _xs[lo]) / maxf(_xs[hi] - _xs[lo], 0.001)
	return lerpf(_ys[lo], _ys[hi], t)

## Тип покрытия в точке (пока единое базовое по всей дороге; патчи можно добавить позже).
func surface_type_at(_x: float) -> int:
	return Surface.base_of(surface)

## Длина дороги по профилю (последняя точка), px. 0 — профиль пуст.
func road_length() -> float:
	return _xs[_xs.size() - 1] if _xs.size() > 0 else 0.0

# ── профиль из кривой ───────────────────────────────────────────────────────────
func _curve() -> Curve2D:
	var p := get_node_or_null("RoadProfile") as Path2D
	return p.curve if p != null else null

func _profile_hash() -> float:
	var c := _curve()
	if c == null:
		return 0.0
	var h := float(c.point_count)
	for i in c.point_count:
		var q := c.get_point_position(i)
		var qi := c.get_point_in(i)
		var qo := c.get_point_out(i)
		h += q.x * 0.731 + q.y * 1.137 + qi.x * 0.29 + qi.y * 0.53 + qo.x * 0.71 + qo.y * 0.97 + float(i)
	return h

func _collect() -> void:
	_xs = PackedFloat32Array()
	_ys = PackedFloat32Array()
	var c := _curve()
	if c == null or c.point_count < 2:
		return
	# Берём ЗАПЕЧЁННЫЕ точки — они следуют кривой Безье (учитывают рукоятки касательных),
	# поэтому в игре рельеф совпадает с тем, что нарисовано в редакторе. Сортируем по x и
	# оставляем строго возрастающие (дорога монотонна по x).
	var pts: Array = Array(c.get_baked_points())
	pts.sort_custom(func(a, b): return a.x < b.x)
	var last_x := -1.0e20
	for q in pts:
		if q.x <= last_x:
			continue
		last_x = q.x
		_xs.append(q.x)
		_ys.append(q.y)

# ── построение графики (одинаково в редакторе и в игре) ──────────────────────────
func _rebuild() -> void:
	_collect()
	if _built != null and is_instance_valid(_built):
		_built.free()
	_built = Node2D.new()
	_built.name = "Built"
	add_child(_built)  # owner не задаём → runtime-геометрия не сериализуется в .tscn
	if _xs.size() < 2:
		return
	var top := _sample_top()
	if ground_texture != null:
		_draw_textured(top)  # земля-спрайтом (трава+грунт), без программерского полотна
		return
	var nrm := _down_normals(top)  # смещаем слои вдоль нормали, а не по вертикали (см. ниже)
	_draw_fill(top)
	_draw_topsoil(top, nrm)
	_draw_specks()
	_draw_shoulder(top, nrm)
	_draw_road(top, nrm)
	_draw_rim(top, nrm)

## Единичные нормали «вниз» (в грунт) в каждой вершине верхней кромки, усреднённые по соседним
## сегментам. Слои дороги смещаем ВДОЛЬ нормали, а не по вертикали: иначе на уклоне вертикальный
## сдвиг даёт разный горизонтальный «увод» у слоёв с разным offset, и они разъезжаются вбок
## относительно перпендикулярного полотна (Line2D) — отсюда кривизна на подъёмах/спусках.
func _down_normals(top: PackedVector2Array) -> PackedVector2Array:
	var n := top.size()
	var out := PackedVector2Array()
	out.resize(n)
	for i in n:
		var a := top[maxi(i - 1, 0)]
		var b := top[mini(i + 1, n - 1)]
		var dir := (b - a).normalized()
		if dir == Vector2.ZERO:
			dir = Vector2.RIGHT
		out[i] = Vector2(-dir.y, dir.x)  # поворот вправо-идущего направления на +90° = «вниз»
	return out

## Земля спрайтом: сплошной тёмный грунт вглубь + лента травы/грунта из текстуры по профилю.
## Лента строится ВДОЛЬ нормали (постоянная перпендикулярная толщина на любом уклоне), а UV.x
## идёт по НАКОПЛЕННОЙ длине дороги — иначе на склоне вертикальная лента истончается и текстура
## косит/растягивается (как было видно на подъёмах). Верх травы садится на линию дороги.
func _draw_textured(top: PackedVector2Array) -> void:
	var fill := Polygon2D.new()
	fill.polygon = _closed_poly(top)
	fill.color = GROUND_DEEP
	_built.add_child(fill)

	var nrm := _down_normals(top)
	# UV.x = длина вдоль дороги (px), чтобы тайлинг был равномерным и на уклонах.
	var us := PackedFloat32Array()
	us.resize(top.size())
	var acc := 0.0
	for i in top.size():
		if i > 0:
			acc += top[i].distance_to(top[i - 1])
		us[i] = acc

	var band_h := TEX_BOTTOM - TEX_GRASS_TOP
	# Нижняя кромка = профиль, сдвинутый вдоль нормали. На выпуклой вершине соседние нормали
	# сходятся и кромка «складывается» (наезжает сама на себя → клин под пиком). Дорога — функция
	# y(x), поэтому держим x нижней кромки НЕубывающим: складка схлопывается в вертикальный шов.
	var bottom := PackedVector2Array()
	bottom.resize(top.size())
	for i in top.size():
		bottom[i] = top[i] + nrm[i] * band_h
	for i in range(1, bottom.size()):
		if bottom[i].x < bottom[i - 1].x:
			var p := bottom[i]
			p.x = bottom[i - 1].x
			bottom[i] = p

	# Ленту режем на квады по сегментам (индексы в polygons): на крутом склоне сдвиг вдоль
	# нормали большой, и единый замкнутый полигон самопересёкся бы (триангуляция «залила» всё
	# травой). Каждый квад триангулируется отдельно — сдвиг ему не страшен. Верх/низ — общие
	# вершины соседних квадов, так что лента без швов.
	var n := top.size()
	var verts := PackedVector2Array()
	var uv := PackedVector2Array()
	verts.resize(n * 2)
	uv.resize(n * 2)
	for i in n:
		verts[i] = top[i]
		uv[i] = Vector2(us[i], TEX_GRASS_TOP)
		verts[n + i] = bottom[i]
		uv[n + i] = Vector2(us[i], TEX_BOTTOM)
	var quads: Array = []
	for i in n - 1:
		quads.append(PackedInt32Array([i, i + 1, n + i + 1, n + i]))

	var ribbon := Polygon2D.new()
	ribbon.polygon = verts
	ribbon.uv = uv
	ribbon.polygons = quads
	ribbon.texture = ground_texture
	ribbon.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED  # тайлинг по горизонтали
	_built.add_child(ribbon)

## Верхняя кромка дороги: профиль, сэмплированный мелким шагом (гладкая нормаль/коллизия),
## с запасом-площадкой за краями.
func _sample_top() -> PackedVector2Array:
	var top := PackedVector2Array()
	var lo := -GROUND_PAD
	var hi := _xs[_xs.size() - 1] + GROUND_PAD
	var x := lo
	while x < hi:
		top.append(Vector2(x, height_at(x)))
		x += 24.0
	top.append(Vector2(hi, height_at(hi)))
	return top

func _closed_poly(top: PackedVector2Array) -> PackedVector2Array:
	var poly := PackedVector2Array(top)
	poly.append(Vector2(top[top.size() - 1].x, 2000.0))
	poly.append(Vector2(top[0].x, 2000.0))
	return poly

func _draw_fill(top: PackedVector2Array) -> void:
	var fill := Polygon2D.new()
	fill.polygon = _closed_poly(top)
	fill.color = GROUND_DIRT_DEEP
	_built.add_child(fill)

func _draw_topsoil(top: PackedVector2Array, nrm: PackedVector2Array) -> void:
	var band := PackedVector2Array(top)
	for i in range(top.size() - 1, -1, -1):
		band.append(top[i] + nrm[i] * TOPSOIL_W)
	var p := Polygon2D.new()
	p.polygon = band
	p.color = GROUND_DIRT_TOP
	_built.add_child(p)

func _draw_shoulder(top: PackedVector2Array, nrm: PackedVector2Array) -> void:
	var line := Line2D.new()
	var pts := PackedVector2Array()
	for i in top.size():
		pts.append(top[i] + nrm[i] * ROAD_BAND_W)
	line.points = pts
	line.width = 14.0
	line.default_color = ROAD_SHOULDER
	_built.add_child(line)

func _draw_road(top: PackedVector2Array, nrm: PackedVector2Array) -> void:
	var line := Line2D.new()
	var pts := PackedVector2Array()
	var y_off := ROAD_BAND_W * 0.5 - 3.0
	for i in top.size():
		pts.append(top[i] + nrm[i] * y_off)
	line.points = pts
	line.width = ROAD_BAND_W
	line.default_color = Surface.color(Surface.base_of(surface))
	_built.add_child(line)

func _draw_rim(top: PackedVector2Array, nrm: PackedVector2Array) -> void:
	var rim := Line2D.new()
	var pts := PackedVector2Array()
	for i in top.size():
		pts.append(top[i] - nrm[i] * 2.0)
	rim.points = pts
	rim.width = 6.0
	rim.default_color = GROUND_RIM
	rim.joint_mode = Line2D.LINE_JOINT_ROUND
	_built.add_child(rim)

func _draw_specks() -> void:
	var lo := -GROUND_PAD
	var hi := _xs[_xs.size() - 1] + GROUND_PAD
	var x := lo + 50.0
	var i := 0
	while x < hi:
		var depth := 26.0 + _hash01(i * 1.7) * (TOPSOIL_W + 130.0)
		var rx := 6.0 + _hash01(i * 2.3) * 13.0
		var ry := rx * (0.55 + _hash01(i * 3.1) * 0.45)
		var dark := (i % 2) == 0
		var blob := Polygon2D.new()
		blob.polygon = _oval(rx, ry, 7)
		blob.position = Vector2(x + _hash01(i * 5.0) * 36.0, height_at(x) + depth)
		blob.color = GROUND_DIRT_DEEP.darkened(0.2) if dark else GROUND_DIRT_TOP.lightened(0.12)
		_built.add_child(blob)
		x += 92.0
		i += 1

func _build_collision() -> void:
	if _xs.size() < 2:
		return
	if _body != null and is_instance_valid(_body):
		_body.free()
	_body = StaticBody2D.new()
	_body.name = "RoadBody"
	var col := CollisionPolygon2D.new()
	col.polygon = _closed_poly(_sample_top())
	_body.add_child(col)
	add_child(_body)

func _hash01(v: float) -> float:
	return fposmod(sin(v * 12.9898 + 7.13) * 43758.5453, 1.0)

func _oval(rx: float, ry: float, n: int) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for k in n:
		var a := TAU * float(k) / float(n)
		pts.append(Vector2(cos(a) * rx, sin(a) * ry))
	return pts
