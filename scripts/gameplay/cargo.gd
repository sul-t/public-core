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
## Масса одного куска угля (кусков много и они мельче — каждый легче ящика).
@export var coal_lump_mass: float = 0.25
## Трение ящика: достаточно, чтобы ехать с машиной, но скользить при резких манёврах.
@export var crate_friction: float = 0.85
## Жёсткий потолок числа ящиков (страховка от чрезмерного штабеля). Фактическое число
## задаёт грузоподъёмность техники (VehicleDB capacity); этот предел — только защита.
@export var max_cargo_count: int = 12
## Через сколько секунд после выпадения ящик исчезает (чтобы не валялся на дороге).
@export var despawn_delay: float = 5.0

## Сколько ящиков загружено всего и сколько уже потеряно.
var total: int = 0
var lost: int = 0

signal cargo_changed(remaining: int, total: int)

var _truck: RigidBody2D
var _bay: Dictionary
var _crates: Array[RigidBody2D] = []
## Вид груза: "crate" (деревянные ящики) либо id насыпного товара из Commodities
## ("coal"/"iron_ore"/"steel" — комковатый груз). Влияет на размер, форму, цвет и массу
## элемента (см. _spawn_item).
var _kind: String = "crate"
var _item_size: Vector2 = VehicleDB.CRATE_SIZE
## Цвет куска насыпного товара (из Commodities); ящики красятся отдельно.
var _lump_color: Color = Color(0.14, 0.14, 0.16)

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
	total = _crates.size()
	cargo_changed.emit(total - lost, total)

## Грузит уже выбранное на источнике число кусков насыпного товара (пресет в поездке —
## раскладка по полу). commodity — id из Commodities ("coal"/"iron_ore"/"steel").
func setup_bulk(truck: RigidBody2D, truck_id: String, count: int, commodity := "coal") -> void:
	setup_bulk_on_body(truck, VehicleDB.get_bay(truck_id), count, commodity)

## То же, что setup_bulk, но для произвольного открытого кузова: например, прицепа.
func setup_bulk_on_body(body: RigidBody2D, bay: Dictionary, count: int, commodity := "coal") -> void:
	_truck = body
	_bay = bay.duplicate(true)
	_set_commodity(commodity)
	if _bay.is_empty() or count <= 0:
		return
	var slots: Array = VehicleDB.cargo_slots_for_bay(_bay, count, _item_size)
	for local_pos in slots:
		_spawn_item(_truck.to_global(local_pos))
	total = _crates.size()
	cargo_changed.emit(total - lost, total)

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
	_item_size = Commodities.size_of(commodity)
	_lump_color = Commodities.color_of(commodity)
	coal_lump_mass = Commodities.mass_of(commodity)

## Сыплет один кусок угля в точке world_pos (вызывает сцена погрузки, пока держат кнопку).
func spawn_lump(world_pos: Vector2) -> void:
	if _bay.is_empty():
		return
	_spawn_item(world_pos)
	total = _crates.size()
	cargo_changed.emit(total - lost, total)

## Сколько кусков/ящиков сейчас реально в кузове (не потеряно и в габаритах) — для шкалы погрузки.
func crates_in_bed() -> int:
	if _truck == null:
		return 0
	var n := 0
	for crate in _crates:
		if not is_instance_valid(crate) or crate.get_meta("lost"):
			continue
		if _on_board(_truck.to_local(crate.global_position)):
			n += 1
	return n

## Строит элемент груза (ящик или кусок угля) и роняет его в точке world_pos.
func _spawn_item(world_pos: Vector2) -> void:
	var bulk := _kind != "crate"
	var crate := RigidBody2D.new()
	crate.mass = coal_lump_mass if bulk else crate_mass
	crate.continuous_cd = RigidBody2D.CCD_MODE_CAST_RAY
	crate.collision_layer = VehicleDB.LAYER_CARGO
	crate.collision_mask = VehicleDB.LAYER_TERRAIN | VehicleDB.LAYER_CHASSIS | VehicleDB.LAYER_CARGO
	var mat := PhysicsMaterial.new()
	mat.friction = crate_friction
	mat.bounce = 0.0
	crate.physics_material_override = mat
	crate.set_meta("lost", false)

	var shape := CollisionShape2D.new()
	if bulk:
		# Комковатый насыпной товар: грубый многоугольник + лёгкий разброс размера/формы.
		var poly := _lump_poly()
		var conv := ConvexPolygonShape2D.new()
		conv.points = poly
		shape.shape = conv
		crate.add_child(shape)
		var vis := Polygon2D.new()
		vis.polygon = poly
		vis.color = _lump_color.lightened(randf() * 0.12)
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

## Грубый комковатый многоугольник куска насыпного товара (8 вершин, неровный радиус ~ _item_size).
func _lump_poly() -> PackedVector2Array:
	var pts := PackedVector2Array()
	var rx := _item_size.x * 0.5
	var ry := _item_size.y * 0.5
	var n := 8
	for i in n:
		var a := TAU * float(i) / float(n)
		var k := 0.72 + randf() * 0.5  # неровность радиуса → комковатость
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
		if crate.get_meta("lost"):
			continue
		if _is_lost(local):
			crate.set_meta("lost", true)
			lost += 1
			cargo_changed.emit(total - lost, total)
			_schedule_despawn(crate)  # потеря деньгами НЕ штрафуется — ящик просто убираем
		elif _on_board(local):
			load_on_board += crate.mass
	# Подвеска держит шасси + груз на борту → её жёсткость масштабируется этой массой.
	_truck.extra_load = load_on_board

## Через despawn_delay секунд убирает выпавший ящик, чтобы он не мешался на дороге.
func _schedule_despawn(crate: RigidBody2D) -> void:
	get_tree().create_timer(despawn_delay).timeout.connect(func() -> void:
		if is_instance_valid(crate):
			crate.queue_free())

## Элемент ещё едет в кузове (в пределах его габаритов по X и не ниже пола).
func _on_board(local: Vector2) -> bool:
	return local.x >= _bay["x_min"] and local.x <= _bay["x_max"] \
		and local.y <= _bay["bottom_y"] + 10.0 and local.y >= _bay["wall_top_y"] - _item_size.y

## Ящик вывалился: упал заметно ниже кузова (на дорогу) или уехал далеко вбок.
func _is_lost(local: Vector2) -> bool:
	return local.y > _bay["bottom_y"] + 50.0 \
		or local.x < _bay["x_min"] - 70.0 or local.x > _bay["x_max"] + 70.0
