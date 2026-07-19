extends Node2D
class_name Cargo
## Груз: отдельные ящики-RigidBody2D, лежащие в открытом кузове грузовика. Держатся
## гравитацией + трением о пол и борта (коллизия шасси). При резком разгоне/торможении
## и кренах груз сдвигается; при перевороте или жёстком ударе вылетает за борт и теряется.
##
## Влияние на физику — естественное: ящики реально давят на кузов (вес → выше эффективный
## центр тяжести, легче опрокинуть; больше инерции → хуже разгон/тормоза). Дополнительно мы
## сообщаем подвеске суммарную массу груза на борту (truck.extra_load), чтобы её жёсткость
## пересчитывалась от фактической нагрузки и гружёная машина не «пробивала» подвеску.

## Масса одного ящика (масса шасси ≈ 4, так что груз заметно утяжеляет).
@export var crate_mass: float = 0.8
## Трение ящика: достаточно, чтобы ехать с машиной, но скользить при резких манёврах.
@export var crate_friction: float = 0.85
## Жёсткий потолок числа ящиков (страховка от чрезмерного штабеля). Фактическое число
## задаёт грузоподъёмность техники (VehicleDB capacity); этот предел — только защита.
@export var max_cargo_count: int = 12
## Через сколько секунд после выпадения ящик исчезает (чтобы не валялся на дороге).
@export var despawn_delay: float = 5.0

var _truck: RigidBody2D
var _bay: Dictionary
var _crates: Array[RigidBody2D] = []
## Материал, который сейчас сыпется из течки. Уже лежащие куски хранят собственный
## cargo_kind в metadata, поэтому в одном Cargo могут одновременно ехать разные товары.
var _kind: String = "crate"

## Загружает деревянные ящики (обычный авто-груз) в кузов. Вызывать после добавления в дерево.
func setup(truck: RigidBody2D, truck_id: String) -> void:
	_truck = truck
	_bay = VehicleDB.get_bay(truck_id)
	if _bay.is_empty():
		return
	var data: Dictionary = VehicleDB.get_truck(truck_id)
	crate_mass = float(data.get("crate_mass", crate_mass))  # per-truck вес ящика
	var slots: Array = VehicleDB.cargo_slots(truck_id, int(data["capacity"]))
	if slots.size() > max_cargo_count:
		slots = slots.slice(0, max_cargo_count)
	for local_pos in slots:
		_spawn_item(_truck.to_global(local_pos))

## Грузит выбранную на источнике массу товара (пресет в поездке — раскладка по полу).
## commodity — id из Commodities ("coal"/"iron_ore"/"steel"), tons — масса в тоннах.
func setup_bulk(truck: RigidBody2D, truck_id: String, tons: float, commodity := "coal") -> void:
	setup_bulk_on_body(truck, VehicleDB.get_bay(truck_id), tons, commodity)

## То же, что setup_bulk, но для произвольного открытого кузова: например, прицепа.
func setup_bulk_on_body(body: RigidBody2D, bay: Dictionary, tons: float, commodity := "coal") -> void:
	_truck = body
	_bay = bay.duplicate(true)
	_set_commodity(commodity)
	var item_count := Commodities.items_for_tons(commodity, tons)
	if _bay.is_empty() or item_count <= 0:
		return
	var item_size := Commodities.size_of(commodity)
	var slots: Array = VehicleDB.cargo_slots_for_bay(_bay, item_count, item_size)
	for local_pos in slots:
		_spawn_item(_truck.to_global(local_pos), commodity)

## Восстанавливает смешанный груз из сохранённой массы в тоннах. Если передана физическая
## раскладка из предыдущей сцены, каждый кусок возвращается на своё место; иначе используется
## запасная укладка рядами для старых сохранений.
func setup_mixed_on_body(
		body: RigidBody2D,
		bay: Dictionary,
		contents: Dictionary,
		layout: Array = []
) -> void:
	_truck = body
	_bay = bay.duplicate(true)
	if _bay.is_empty():
		return
	if _restore_saved_layout(contents, layout):
		return
	var ids: Array = contents.keys()
	ids.sort()
	var items: Array[String] = []
	var slot_size := Vector2.ZERO
	for commodity_value in ids:
		var commodity := str(commodity_value)
		var item_count := Commodities.items_for_tons(commodity, float(contents[commodity_value]))
		if not Commodities.has(commodity) or item_count <= 0:
			continue
		var item_size := Commodities.size_of(commodity)
		slot_size.x = maxf(slot_size.x, item_size.x)
		slot_size.y = maxf(slot_size.y, item_size.y)
		for _i in item_count:
			items.append(commodity)
	var slots := VehicleDB.cargo_slots_for_bay(_bay, items.size(), slot_size)
	for i in mini(items.size(), slots.size()):
		_spawn_item(_truck.to_global(slots[i]), items[i])

## Восстанавливает только полную и корректную раскладку: неполные/старые данные не должны
## незаметно удалять товар, поэтому при любом несовпадении вызывающий код построит сетку.
func _restore_saved_layout(contents: Dictionary, layout: Array) -> bool:
	if layout.is_empty():
		return false
	var expected := {}
	for commodity_value in contents:
		var commodity := str(commodity_value)
		if Commodities.has(commodity):
			expected[commodity] = Commodities.items_for_tons(
				commodity,
				float(contents[commodity_value])
			)
	var actual := {}
	var validated: Array[Dictionary] = []
	for value in layout:
		if typeof(value) != TYPE_DICTIONARY:
			return false
		var entry: Dictionary = value
		var kind := str(entry.get("kind", ""))
		if not expected.has(kind):
			return false
		var local_pos := Vector2(float(entry.get("x", 0.0)), float(entry.get("y", 0.0)))
		if not _on_board(local_pos, Commodities.size_of(kind)):
			return false
		actual[kind] = int(actual.get(kind, 0)) + 1
		validated.append({
			"kind": kind,
			"position": local_pos,
			"rotation": float(entry.get("rotation", 0.0)),
		})
	if actual != expected:
		return false
	for entry in validated:
		var crate := _spawn_item(
			_truck.to_global(entry["position"]),
			str(entry["kind"])
		)
		crate.global_rotation = _truck.global_rotation + float(entry["rotation"])
	return true

## Готовит кузов к «высыпанию» товара (сцена погрузки): кузов пустой, куски сыплем spawn_lump.
func begin_pour(truck: RigidBody2D, truck_id: String, commodity := "coal") -> void:
	begin_pour_on_body(truck, VehicleDB.get_bay(truck_id), commodity)

func begin_pour_on_body(body: RigidBody2D, bay: Dictionary, commodity := "coal") -> void:
	_truck = body
	_bay = bay.duplicate(true)
	_set_commodity(commodity)

## Настраивает вид/размер/цвет/массу куска под выбранный товар.
func _set_commodity(commodity: String) -> void:
	_kind = commodity

## Сыплет один кусок угля в точке world_pos (вызывает сцена погрузки, пока держат кнопку).
func spawn_lump(world_pos: Vector2, commodity := "") -> void:
	if _bay.is_empty():
		return
	_spawn_item(world_pos, commodity if commodity != "" else _kind)

## Масса каждого материала, который физически остаётся в кузове, в тоннах.
func tons_on_board() -> Dictionary:
	var contents := {}
	if _truck == null:
		return contents
	for crate in _crates:
		if not is_instance_valid(crate) or crate.get_meta("lost"):
			continue
		var item_size: Vector2 = crate.get_meta("item_size", VehicleDB.CRATE_SIZE)
		if not _on_board(_truck.to_local(crate.global_position), item_size):
			continue
		var commodity := str(crate.get_meta("cargo_kind", "crate"))
		if Commodities.has(commodity):
			contents[commodity] = snappedf(
				float(contents.get(commodity, 0.0)) + Commodities.mass_of(commodity),
				0.001
			)
	return contents

func commodity_tons_on_board(commodity: String) -> float:
	return float(tons_on_board().get(commodity, 0.0))

func total_tons_on_board() -> float:
	var total_tons := 0.0
	for tons in tons_on_board().values():
		total_tons += float(tons)
	return snappedf(total_tons, 0.001)

## Снимок фактически лежащих в кузове кусков в локальных координатах кузова.
func layout_on_board() -> Array[Dictionary]:
	var layout: Array[Dictionary] = []
	if _truck == null:
		return layout
	for crate in _crates:
		if not is_instance_valid(crate) or crate.get_meta("lost"):
			continue
		var item_size: Vector2 = crate.get_meta("item_size", VehicleDB.CRATE_SIZE)
		var local_pos := _truck.to_local(crate.global_position)
		if not _on_board(local_pos, item_size):
			continue
		layout.append({
			"kind": str(crate.get_meta("cargo_kind", "crate")),
			"x": local_pos.x,
			"y": local_pos.y,
			"rotation": wrapf(crate.global_rotation - _truck.global_rotation, -PI, PI),
		})
	return layout

## Строит элемент груза (ящик или кусок угля) и роняет его в точке world_pos.
func _spawn_item(world_pos: Vector2, commodity := "") -> RigidBody2D:
	var kind := commodity if commodity != "" else _kind
	var bulk := kind != "crate" and Commodities.has(kind)
	var item_size := Commodities.size_of(kind) if bulk else VehicleDB.CRATE_SIZE
	var crate := RigidBody2D.new()
	crate.mass = Commodities.mass_of(kind) if bulk else crate_mass
	crate.continuous_cd = RigidBody2D.CCD_MODE_CAST_RAY
	crate.collision_layer = VehicleDB.LAYER_CARGO
	crate.collision_mask = VehicleDB.LAYER_TERRAIN | VehicleDB.LAYER_CHASSIS | VehicleDB.LAYER_CARGO
	var mat := PhysicsMaterial.new()
	mat.friction = crate_friction
	mat.bounce = 0.0
	crate.physics_material_override = mat
	crate.set_meta("lost", false)
	crate.set_meta("cargo_kind", kind)
	crate.set_meta("item_size", item_size)

	var shape := CollisionShape2D.new()
	if bulk:
		# Комковатый насыпной товар: грубый многоугольник + лёгкий разброс размера/формы.
		var poly := _lump_poly(item_size)
		var conv := ConvexPolygonShape2D.new()
		# Случайный радиус иногда образует вогнутую визуальную форму. Физическая форма
		# должна оставаться выпуклой, иначе Godot отбрасывает часть точек с warning.
		conv.points = Geometry2D.convex_hull(poly)
		shape.shape = conv
		crate.add_child(shape)
		var vis := Polygon2D.new()
		vis.polygon = poly
		vis.color = Commodities.color_of(kind).lightened(randf() * 0.12)
		crate.add_child(vis)
	else:
		var rect := RectangleShape2D.new()
		rect.size = VehicleDB.CRATE_SIZE
		shape.shape = rect
		crate.add_child(shape)
		var half := VehicleDB.CRATE_SIZE * 0.5
		var vis := Polygon2D.new()
		vis.polygon = PackedVector2Array([
			Vector2(-half.x, -half.y), Vector2(half.x, -half.y),
			Vector2(half.x, half.y), Vector2(-half.x, half.y)])
		vis.color = Color(0.62, 0.47, 0.28)
		crate.add_child(vis)
		# Полоски-«стяжки» для читаемости вращения ящика.
		var band := Line2D.new()
		band.points = PackedVector2Array([Vector2(-half.x, 0), Vector2(half.x, 0)])
		band.width = 2.0
		band.default_color = Color(0.40, 0.30, 0.18)
		crate.add_child(band)

	add_child(crate)
	crate.global_position = world_pos
	if bulk:
		crate.rotation = randf() * TAU
	_crates.append(crate)
	return crate

## Грубый комковатый многоугольник куска насыпного товара (8 вершин).
func _lump_poly(item_size: Vector2) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var rx := item_size.x * 0.5
	var ry := item_size.y * 0.5
	var n := 8
	for i in n:
		var a := TAU * float(i) / float(n)
		# Не выходим за item_size, чтобы восстановленная насыпь не начинала сцену
		# с пересекающимися коллизиями и не разлеталась от искусственного импульса.
		var k := 0.72 + randf() * 0.28
		pts.append(Vector2(cos(a) * rx * k, sin(a) * ry * k))
	return pts

func _physics_process(_delta: float) -> void:
	if _truck == null or _crates.is_empty():
		return
	var load_on_board := 0.0
	for crate in _crates:
		if not is_instance_valid(crate):
			continue  # уже исчез после выпадения
		var local := _truck.to_local(crate.global_position)
		var item_size: Vector2 = crate.get_meta("item_size", VehicleDB.CRATE_SIZE)
		if crate.get_meta("lost"):
			continue
		if _is_lost(local, item_size):
			crate.set_meta("lost", true)
			_schedule_despawn(crate)  # потеря деньгами НЕ штрафуется — ящик просто убираем
		elif _on_board(local, item_size):
			load_on_board += crate.mass
	# Подвеска держит шасси + груз на борту → её жёсткость масштабируется этой массой.
	_truck.extra_load = load_on_board

## Через despawn_delay секунд убирает выпавший ящик, чтобы он не мешался на дороге.
func _schedule_despawn(crate: RigidBody2D) -> void:
	get_tree().create_timer(despawn_delay).timeout.connect(func() -> void:
		if is_instance_valid(crate):
			crate.queue_free())

## Элемент ещё едет в кузове (в пределах его габаритов по X и не ниже пола).
func _on_board(local: Vector2, item_size: Vector2) -> bool:
	# Штабель может быть выше бортов (особенно при смешанном грузе). Пока кусок находится
	# над площадью кузова и не упал ниже пола, считаем его перевозимым; боковое выпадение
	# и падение на дорогу отдельно фиксирует _is_lost.
	var stack_top := float(_bay["wall_top_y"]) - maxf(item_size.y, 240.0)
	return local.x >= _bay["x_min"] and local.x <= _bay["x_max"] \
		and local.y <= _bay["bottom_y"] + 10.0 and local.y >= stack_top

## Ящик вывалился: упал заметно ниже кузова (на дорогу) или уехал далеко вбок.
func _is_lost(local: Vector2, _item_size: Vector2) -> bool:
	return local.y > _bay["bottom_y"] + 50.0 \
		or local.x < _bay["x_min"] - 70.0 or local.x > _bay["x_max"] + 70.0
