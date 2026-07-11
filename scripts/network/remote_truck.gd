extends Node2D
class_name RemoteTruck
## Визуальная копия чужой машины в сетевой поездке. БЕЗ физики и коллизий — только рисуется
## и интерполирует присланные по сети трансформы (см. network_manager.gd / drive_net_sync.gd).
## Раз нет физ-тела, столкновения машин невозможны (этап 1). Геометрия строится тем же
## билдером, что и у своей машины (VehicleDB.build_vehicle): тягач рисуется вместе с прицепом
## как одно жёсткое тело (без артикуляции — приемлемое упрощение для v1).

## Задержка интерполяции (с): рендерим прошлое, чтобы сглаживать сетевой джиттер.
## 0.15 с даёт запас снимков в буфере при неравномерной доставке по Wi-Fi (меньше рывков),
## ценой того, что чужая машина видна на ~150 мс «в прошлом» — на глаз незаметно.
const INTERP_DELAY := 0.15

## Колёса (Node2D) для прокрутки.
var _wheels: Array[Node2D] = []
## Снимки состояния {x,y,rot,gs,dws,stamp}, по возрастанию stamp.
var _buffer: Array = []
## Подпись-имя над машиной.
var _name_label: Label = null

## Строит визуал по технике/прицепу и подписывает именем игрока. mirrored=true — встречный
## игрок: зеркалим узел по горизонтали (scale.x=-1), чтобы машина «смотрела» влево; подпись
## имени контр-зеркалим, чтобы текст читался нормально.
func setup(truck_id: String, trailer_id: String, player_name: String, mirrored := false) -> void:
	_wheels = VehicleDB.build_vehicle(self, truck_id, trailer_id)
	if mirrored:
		scale.x = -1.0

	_name_label = Label.new()
	_name_label.text = player_name
	if mirrored:
		_name_label.scale.x = -1.0  # компенсируем зеркало родителя — текст нормальный
	_name_label.position = Vector2(-60, -110)
	_name_label.size = Vector2(120, 24)
	_name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_name_label.add_theme_font_size_override("font_size", 16)
	_name_label.add_theme_color_override("font_color", Color(0.85, 1.0, 0.9))
	_name_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_name_label.add_theme_constant_override("outline_size", 5)
	add_child(_name_label)

## Принимает новый снимок состояния (уже со stamp по локальным часам получателя).
func push_snapshot(snap: Dictionary) -> void:
	_buffer.append(snap)
	while _buffer.size() > 8:
		_buffer.pop_front()

func _process(dt: float) -> void:
	if _buffer.is_empty():
		return
	var render_time := Time.get_ticks_msec() / 1000.0 - INTERP_DELAY
	var gs := _sample_at(render_time)
	# Подпись имени держим горизонтально (не наклоняем вместе с машиной).
	if _name_label != null:
		_name_label.rotation = -rotation
	# Прокрутка колёс по скорости вдоль дороги (визуально достаточно gs для всех колёс).
	for w in _wheels:
		w.rotation += gs * dt / VehicleDB.WHEEL_R

## Ставит position/rotation по двум снимкам вокруг render_time; возвращает gs для колёс.
func _sample_at(render_time: float) -> float:
	# До первого снимка — держим самый старый; после последнего — держим самый свежий.
	if render_time <= float(_buffer[0]["stamp"]):
		_apply(_buffer[0])
		return float(_buffer[0].get("gs", 0.0))
	var last: Dictionary = _buffer[_buffer.size() - 1]
	if render_time >= float(last["stamp"]):
		_apply(last)
		return float(last.get("gs", 0.0))
	for i in range(_buffer.size() - 1):
		var a: Dictionary = _buffer[i]
		var b: Dictionary = _buffer[i + 1]
		var ta := float(a["stamp"])
		var tb := float(b["stamp"])
		if render_time >= ta and render_time <= tb:
			var f := 0.0 if tb <= ta else (render_time - ta) / (tb - ta)
			position = Vector2(lerpf(float(a["x"]), float(b["x"]), f),
					lerpf(float(a["y"]), float(b["y"]), f))
			rotation = lerp_angle(float(a["rot"]), float(b["rot"]), f)
			return lerpf(float(a.get("gs", 0.0)), float(b.get("gs", 0.0)), f)
	return float(last.get("gs", 0.0))

## Жёстко ставит трансформ по снимку (на краях буфера).
func _apply(snap: Dictionary) -> void:
	position = Vector2(float(snap["x"]), float(snap["y"]))
	rotation = float(snap["rot"])
