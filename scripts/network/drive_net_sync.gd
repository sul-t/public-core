extends Node
class_name DriveNetSync
## Мост сетевой поездки: рассылает состояние СВОЕЙ машины и держит визуальные копии чужих
## (remote_truck.gd) для пиров, едущих тот же отрезок дороги.
## Добавляется в drive.tscn только когда Net.is_online (см. drive.gd). Своя физика не трогается.

## Частота рассылки состояния (Гц) — реже физики (120), чтобы не забивать канал.
## 30/с: снимки чаще → интерполяция плавнее; трафик мизерный (десятки байт на снимок).
const SEND_HZ := 30.0
const SEND_INTERVAL := 1.0 / SEND_HZ

## Шаг при оценке наклона рельефа (px) — для угла посадки чужой машины на склоне.
const SLOPE_DX := 24.0

var _truck: RigidBody2D = null
var _route_key: String = ""
## Ненаправленный ключ отрезка: совпадает у обоих направлений одной дороги.
var _edge_key: String = ""
## Сэмплер высоты ЛОКАЛЬНОГО рельефа Callable(x)->float (drive.gd._surface_y): сажаем
## чужие машины на свою землю, чтобы на МОЁМ экране все стояли на одних холмах.
var _surface_y: Callable
var _send_accum: float = 0.0
## peer_id -> RemoteTruck (визуальная копия).
var _remotes: Dictionary = {}
## peer_id -> последний скормленный RemoteTruck stamp (чтобы не дублировать снимки).
var _last_stamp: Dictionary = {}

## Подключает к локальной машине и фиксирует ключи маршрута/отрезка и сэмплер рельефа.
func setup(truck: RigidBody2D, route_key: String, edge_key: String, surface_y: Callable) -> void:
	_truck = truck
	_route_key = route_key
	_edge_key = edge_key
	_surface_y = surface_y
	Net.local_route_key = route_key
	Net.clear_remote_for_scene()

func _process(dt: float) -> void:
	if not Net.is_online or _truck == null:
		return
	_send_accum += dt
	if _send_accum >= SEND_INTERVAL:
		_send_accum = 0.0
		_send_state()
	_sync_remotes()

## Рассылает снимок состояния своей машины. "key" — направленный (откуда>куда), "edge" —
## ненаправленный отрезок: получатель по edge понимает, что мы на той же дороге.
func _send_state() -> void:
	Net.broadcast_state({
		"key": _route_key,
		"edge": _edge_key,
		"x": _truck.global_position.x,
		"y": _truck.global_position.y,
		"rot": _truck.rotation,
		"gs": _truck.ground_speed,
		"dws": _truck.drive_wheel_speed,
		"rpm": _truck.engine_rpm,
	})

## Спавнит/обновляет/удаляет визуальные копии чужих машин по снимкам из Net.remote_states.
## Матчим по ОТРЕЗКУ (edge), а не по направлению: оба направления теперь используют один
## и тот же кадр дороги без разворота координат.
func _sync_remotes() -> void:
	var matching: Dictionary = {}
	for peer in Net.remote_states:
		var buf: Array = Net.remote_states[peer]
		if buf.is_empty():
			continue
		var latest: Dictionary = buf[buf.size() - 1]
		if str(latest.get("edge", "")) != _edge_key:
			continue  # не на нашей дороге — не показываем
		matching[peer] = true
		var node: RemoteTruck = _remotes.get(peer)
		if node == null:
			node = _spawn_remote(peer)
		var last_stamp: float = _last_stamp.get(peer, -1.0)
		for snap in buf:
			var s := float(snap["stamp"])
			if s > last_stamp:
				node.push_snapshot(_to_local_frame(snap))
				last_stamp = s
		_last_stamp[peer] = last_stamp

	# Убираем копии пиров, которые отвалились или съехали на другую дорогу.
	for peer in _remotes.keys():
		if not matching.has(peer):
			_remotes[peer].queue_free()
			_remotes.erase(peer)
			_last_stamp.erase(peer)

## Пересаживает снимок чужой машины на наш рельеф. Координату x берём как есть: оба
## направления одного ребра едут по одной ориентации дороги без зеркалирования.
## Высоту и наклон берём из ЛОКАЛЬНОГО рельефа под x (а не из присланного y), чтобы на
## МОЁМ экране обе машины стояли на одних холмах. Сохраняем stamp/gs для интерполяции и колёс.
func _to_local_frame(snap: Dictionary) -> Dictionary:
	var x := float(snap.get("x", 0.0))
	return {
		"x": x,
		"y": _surface_y.call(x) + _ride_offset(),
		"rot": _slope_angle(x),
		"gs": float(snap.get("gs", 0.0)),
		"stamp": snap.get("stamp", 0.0),
	}

## Высота кузова над дорогой у локальной машины (origin минус рельеф под ней) — тем же
## смещением сажаем чужие машины, чтобы они стояли на полотне, а не в земле/в воздухе.
func _ride_offset() -> float:
	return _truck.global_position.y - _surface_y.call(_truck.global_position.x)

## Угол наклона локального рельефа в точке x (касательная профиля _surface_y, y вниз).
func _slope_angle(x: float) -> float:
	var y0: float = _surface_y.call(x - SLOPE_DX)
	var y1: float = _surface_y.call(x + SLOPE_DX)
	return atan2(y1 - y0, SLOPE_DX * 2.0)

func _spawn_remote(peer: int) -> RemoteTruck:
	var info: Dictionary = Net.players.get(peer, {})
	var node := RemoteTruck.new()
	node.name = "Remote_%d" % peer
	# Добавляем в корень сцены поездки — координаты уже пересажены в наш кадр (_to_local_frame).
	get_parent().add_child(node)
	node.setup(str(info.get("truck", "dodge")), str(info.get("trailer", "")),
			str(info.get("name", "Игрок")), false)
	_remotes[peer] = node
	return node
