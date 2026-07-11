extends Node
## Менеджер сетевой сессии (autoload "Net"). Этап 1 — кооп-конвой по ENet (прямой IP).
##
## Модель: каждый клиент АВТОРИТЕТЕН над своей машиной (его физику считает truck.gd как и в
## одиночке). Чужие машины — чисто визуальные ноды (remote_truck.gd), интерполирующие
## присланные трансформы; своего физ-тела у них нет, поэтому столкновения машин «выключены».
## Террейн не передаём — он детерминирован из параметров маршрута (см. drive.gd).
##
## Видимость: два игрока видят друг друга, только если едут ОДИН отрезок В ТУ ЖЕ сторону —
## совпадает route_key ("<откуда>><куда>"), а значит и кадр координат (см. drive_net_sync.gd).
##
## Экономика/прокачка/топливо/сейв остаются ЛОКАЛЬНЫМИ у каждого (GameState не сетевой).

## Порт по умолчанию для хоста/подключения.
const DEFAULT_PORT := 24565
## Сколько последних снимков состояния держим на пира (для интерполяции с задержкой).
const STATE_BUFFER := 6
## Локальные настройки сетевого меню. Пароль сюда никогда не записывается.
const SETTINGS_PATH := "user://network.cfg"
const SETTINGS_SECTION := "network"
const LAST_HOST_KEY := "last_host_endpoint"
const MIN_PASSWORD_LENGTH := 8
const MAX_PASSWORD_LENGTH := 128
const MAX_PLAYER_NAME_LENGTH := 32
const MAX_STATE_STRING_LENGTH := 64
const HANDSHAKE_TIMEOUT := 5.0
const MIN_STATE_INTERVAL_MSEC := 20
const MAX_POSITION := 10_000_000.0
const MAX_SPEED := 10_000.0
const MAX_RPM := 20_000.0

## Идёт ли сейчас сетевая сессия (хост поднят или мы подключены).
var is_online: bool = false
## Мы — хост (сервер) этой сессии.
var is_host: bool = false
## Имя локального игрока (показывается в лобби и над машиной у других).
var local_name: String = ""
## Ключ текущего маршрута локального игрока ("<откуда>><куда>") — задаётся в поездке.
var local_route_key: String = ""
## Порт, на котором поднят хост (для подсказки адреса в лобби).
var host_port: int = DEFAULT_PORT
## IP хоста текущей сессии. У клиента сохраняется введённый адрес, у хоста — его LAN IP.
var host_ip: String = ""
## Последний адрес, к которому пользователь пытался подключиться. Хранится локально.
var last_host_endpoint: String = ""
## Хэш пароля текущей комнаты. Это LAN-фильтр входа, не криптографическая защита канала.
var session_password_hash: String = ""
var _pending_join_password_hash: String = ""
var _join_accepted: bool = false
var _join_rejected: bool = false
var _authenticated_peers: Dictionary = {}
var _pending_challenges: Dictionary = {}
var _last_state_msec: Dictionary = {}

## Лобби: peer_id -> {"name": String, "truck": String, "trailer": String}.
var players: Dictionary = {}
## Мир: peer_id -> Array снимков {key,x,y,rot,gs,dws,rpm,stamp} (кольцо длиной STATE_BUFFER).
var remote_states: Dictionary = {}

signal lobby_changed
signal connected_ok
signal connection_failed_signal
signal connection_rejected_signal
signal server_left

func _ready() -> void:
	_load_network_settings()
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)

## Имя по умолчанию из окружения (логин ОС), иначе «Игрок».
func default_name() -> String:
	var n := OS.get_environment("USER")
	if n.is_empty():
		n = OS.get_environment("USERNAME")
	return n if not n.is_empty() else "Игрок"

## Локальный IPv4 в LAN (чтобы показать его в лобби как адрес для подключения второго
## устройства). Выбираем приватный адрес (192.168.x / 10.x / 172.16-31.x), пропуская
## loopback/IPv6/link-local. Если не нашли приватный — отдаём первый не-loopback IPv4.
func local_ip() -> String:
	var private := []   # приватные адреса (10/172.16-31/192.168)
	var other := []     # прочие не-loopback IPv4
	for addr in IP.get_local_addresses():
		if not (addr is String) or addr.count(".") != 3:
			continue  # только IPv4
		if addr.begins_with("127.") or addr.begins_with("169.254."):
			continue  # loopback / link-local
		if addr.begins_with("192.168.") or addr.begins_with("10.") or _is_172_private(addr):
			private.append(addr)
		else:
			other.append(addr)
	# Домашний Wi-Fi чаще всего 192.168.x — предпочитаем его (а не VPN-подобные 10.x).
	for addr in private:
		if addr.begins_with("192.168."):
			return addr
	if not private.is_empty():
		return private[0]
	return other[0] if not other.is_empty() else "—"

func _is_172_private(addr: String) -> bool:
	if not addr.begins_with("172."):
		return false
	var second := addr.split(".")[1].to_int()
	return second >= 16 and second <= 31

# ── Подъём / подключение сессии ───────────────────────────────────────────────────
## Поднимает сервер на порту. Возвращает true при успехе.
func host_game(port: int = DEFAULT_PORT, password: String = "") -> bool:
	if not is_valid_password(password):
		push_warning("Пароль комнаты должен содержать от %d до %d символов" % [MIN_PASSWORD_LENGTH, MAX_PASSWORD_LENGTH])
		return false
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(port)
	if err != OK:
		push_warning("Не удалось поднять сервер на порту %d: ошибка %d" % [port, err])
		return false
	multiplayer.multiplayer_peer = peer
	is_online = true
	is_host = true
	host_port = port
	host_ip = local_ip()
	session_password_hash = _password_hash(password)
	_pending_join_password_hash = ""
	_join_accepted = true
	_join_rejected = false
	_authenticated_peers = {multiplayer.get_unique_id(): true}
	_pending_challenges.clear()
	_last_state_msec.clear()
	_ensure_local_name()
	_register_self()
	lobby_changed.emit()
	return true

## Подключается к хосту по адресу/порту. Возвращает true, если запуск подключения удался
## (фактический результат придёт сигналом connected_ok / connection_failed_signal).
func join_game(ip: String, port: int = DEFAULT_PORT, password: String = "") -> bool:
	if not is_valid_password(password):
		push_warning("Пароль комнаты должен содержать от %d до %d символов" % [MIN_PASSWORD_LENGTH, MAX_PASSWORD_LENGTH])
		return false
	_remember_host_endpoint(ip, port)
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(ip, port)
	if err != OK:
		push_warning("Не удалось подключиться к %s:%d: ошибка %d" % [ip, port, err])
		return false
	multiplayer.multiplayer_peer = peer
	is_online = true
	is_host = false
	host_ip = ip
	host_port = port
	_pending_join_password_hash = _password_hash(password)
	_join_accepted = false
	_join_rejected = false
	_ensure_local_name()
	return true

## Завершает сессию и сбрасывает состояние.
func leave() -> void:
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null
	is_online = false
	is_host = false
	host_ip = ""
	local_route_key = ""
	session_password_hash = ""
	_pending_join_password_hash = ""
	_join_accepted = false
	_join_rejected = false
	players.clear()
	remote_states.clear()
	_authenticated_peers.clear()
	_pending_challenges.clear()
	_last_state_msec.clear()
	lobby_changed.emit()

## Подсказка для поля «адрес хоста». По умолчанию сохраняем привычный localhost:порт.
func suggested_host_endpoint() -> String:
	return last_host_endpoint if not last_host_endpoint.is_empty() else "127.0.0.1:%d" % DEFAULT_PORT

## Адрес, который нужно показать в лобби и хосту, и подключившемуся игроку.
func current_host_endpoint() -> String:
	var ip := host_ip
	if ip.is_empty() and is_host:
		ip = local_ip()
	return "%s:%d" % [ip if not ip.is_empty() else "—", host_port]

func _remember_host_endpoint(ip: String, port: int) -> void:
	var clean_ip := ip.strip_edges()
	if clean_ip.is_empty():
		return
	last_host_endpoint = "%s:%d" % [clean_ip, port]
	var config := ConfigFile.new()
	config.set_value(SETTINGS_SECTION, LAST_HOST_KEY, last_host_endpoint)
	var err := config.save(SETTINGS_PATH)
	if err != OK:
		push_warning("Не удалось сохранить последний адрес хоста: ошибка %d" % err)

func _load_network_settings() -> void:
	var config := ConfigFile.new()
	if config.load(SETTINGS_PATH) != OK:
		return
	var endpoint: Variant = config.get_value(SETTINGS_SECTION, LAST_HOST_KEY, "")
	if endpoint is String:
		last_host_endpoint = (endpoint as String).strip_edges()

func _ensure_local_name() -> void:
	local_name = _sanitize_player_name(local_name)
	if local_name.is_empty():
		local_name = _sanitize_player_name(default_name())

func is_valid_password(password: String) -> bool:
	var length := password.strip_edges().length()
	return length >= MIN_PASSWORD_LENGTH and length <= MAX_PASSWORD_LENGTH

func _password_hash(password: String) -> String:
	return password.strip_edges().sha256_text()

func _challenge_response(password_hash: String, challenge: String) -> String:
	var crypto := Crypto.new()
	var digest := crypto.hmac_digest(HashingContext.HASH_SHA256,
			password_hash.to_utf8_buffer(), challenge.to_utf8_buffer())
	return digest.hex_encode()

func _constant_time_equal(left: String, right: String) -> bool:
	var left_bytes := left.to_utf8_buffer()
	var right_bytes := right.to_utf8_buffer()
	var difference := left_bytes.size() ^ right_bytes.size()
	var count := maxi(left_bytes.size(), right_bytes.size())
	for index in count:
		var left_byte := left_bytes[index] if index < left_bytes.size() else 0
		var right_byte := right_bytes[index] if index < right_bytes.size() else 0
		difference |= left_byte ^ right_byte
	return difference == 0

func _sanitize_player_name(value: String) -> String:
	var result := ""
	for index in value.strip_edges().length():
		var code := value.strip_edges().unicode_at(index)
		if code >= 32 and code != 127:
			result += value.strip_edges()[index]
	return result.left(MAX_PLAYER_NAME_LENGTH).strip_edges()

func _normalized_vehicle(truck: String, trailer: String) -> Dictionary:
	var truck_id := truck if VehicleDB.is_truck_available(truck) else VehicleDB.first_available_truck_id()
	return {
		"truck": truck_id,
		"trailer": VehicleDB.trailer_for_truck(truck_id, trailer),
	}

## Добавляет себя в лобби (текущая выбранная техника берётся из GameState).
func _register_self() -> void:
	players[multiplayer.get_unique_id()] = {
		"name": local_name,
		"truck": GameState.selected_truck,
		"trailer": GameState.selected_trailer,
	}

# ── Сигналы соединения ──────────────────────────────────────────────────────────
func _on_connected_to_server() -> void:
	# Хост пришлёт одноразовый challenge. Постоянный хэш пароля по сети не передаётся.
	pass

func _on_connection_failed() -> void:
	is_online = false
	is_host = false
	_join_accepted = false
	_join_rejected = false
	multiplayer.multiplayer_peer = null
	connection_failed_signal.emit()

func _on_server_disconnected() -> void:
	# Хост ушёл — обрываем сессию у клиента.
	var was_rejected := _join_rejected
	is_online = false
	is_host = false
	_join_accepted = false
	_join_rejected = false
	multiplayer.multiplayer_peer = null
	players.clear()
	remote_states.clear()
	if was_rejected:
		connection_rejected_signal.emit()
	else:
		server_left.emit()
	lobby_changed.emit()

func _on_peer_connected(id: int) -> void:
	if not is_host:
		return
	var challenge := Crypto.new().generate_random_bytes(32).hex_encode()
	_pending_challenges[id] = challenge
	receive_challenge.rpc_id(id, challenge)
	get_tree().create_timer(HANDSHAKE_TIMEOUT).timeout.connect(func() -> void:
		if not is_host or _authenticated_peers.has(id):
			return
		_pending_challenges.erase(id)
		var peer := multiplayer.multiplayer_peer as ENetMultiplayerPeer
		if peer != null:
			peer.disconnect_peer(id)
	)

func _on_peer_disconnected(id: int) -> void:
	players.erase(id)
	remote_states.erase(id)
	_authenticated_peers.erase(id)
	_pending_challenges.erase(id)
	_last_state_msec.erase(id)
	lobby_changed.emit()

@rpc("authority", "reliable")
func receive_challenge(challenge: String) -> void:
	if is_host or challenge.length() != 64:
		return
	var response := _challenge_response(_pending_join_password_hash, challenge)
	request_join.rpc_id(1, local_name, GameState.selected_truck, GameState.selected_trailer, response)

# ── Лобби (надёжные RPC) ──────────────────────────────────────────────────────────
@rpc("any_peer", "reliable")
func request_join(name: String, truck: String, trailer: String, response: String) -> void:
	if not is_host:
		return
	var sender := multiplayer.get_remote_sender_id()
	if _authenticated_peers.has(sender) or not _pending_challenges.has(sender):
		return
	var challenge := str(_pending_challenges[sender])
	var expected := _challenge_response(session_password_hash, challenge)
	_pending_challenges.erase(sender)
	if not _constant_time_equal(response, expected):
		reject_join.rpc_id(sender)
		var rejected_id := sender
		get_tree().create_timer(0.25).timeout.connect(func() -> void:
			var peer := multiplayer.multiplayer_peer as ENetMultiplayerPeer
			if peer != null:
				peer.disconnect_peer(rejected_id))
		return
	_authenticated_peers[sender] = true
	var vehicle := _normalized_vehicle(truck, trailer)
	var clean_name := _sanitize_player_name(name)
	if clean_name.is_empty():
		clean_name = "Игрок"
	players[sender] = {"name": clean_name, "truck": vehicle["truck"], "trailer": vehicle["trailer"]}
	for peer_id in players:
		var info: Dictionary = players[peer_id]
		sync_player.rpc_id(sender, int(peer_id), str(info.get("name", "Игрок")),
				str(info.get("truck", "dodge")), str(info.get("trailer", "")))
	sync_player.rpc(sender, clean_name, vehicle["truck"], vehicle["trailer"])
	lobby_changed.emit()

@rpc("authority", "reliable")
func sync_player(peer_id: int, name: String, truck: String, trailer: String) -> void:
	players[peer_id] = {"name": name, "truck": truck, "trailer": trailer}
	if not is_host and peer_id == multiplayer.get_unique_id() and not _join_accepted:
		_join_accepted = true
		_register_self()
		connected_ok.emit()
	lobby_changed.emit()

@rpc("authority", "reliable")
func reject_join() -> void:
	_join_rejected = true

@rpc("any_peer", "reliable")
func update_vehicle(truck: String, trailer: String) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if not _is_authenticated_sender(sender) or not players.has(sender):
		return
	var vehicle := _normalized_vehicle(truck, trailer)
	players[sender]["truck"] = vehicle["truck"]
	players[sender]["trailer"] = vehicle["trailer"]
	lobby_changed.emit()

func _is_authenticated_sender(sender: int) -> bool:
	return _authenticated_peers.has(sender) if is_host else players.has(sender)

## Обновляет локальную технику и рассылает её другим (вызывать при смене в гараже/прицепе).
func set_local_vehicle(truck: String, trailer: String) -> void:
	if not is_online:
		return
	if players.has(multiplayer.get_unique_id()):
		players[multiplayer.get_unique_id()]["truck"] = truck
		players[multiplayer.get_unique_id()]["trailer"] = trailer
	update_vehicle.rpc(truck, trailer)
	lobby_changed.emit()

# ── Мир (ненадёжные RPC, ~20 Гц из drive_net_sync) ─────────────────────────────────
## Рассылает снимок состояния своей машины всем пирам.
func broadcast_state(state: Dictionary) -> void:
	if not is_online:
		return
	push_state.rpc(state)

@rpc("any_peer", "unreliable_ordered")
func push_state(state: Dictionary) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if not _is_authenticated_sender(sender):
		return
	var now := Time.get_ticks_msec()
	if now - int(_last_state_msec.get(sender, 0)) < MIN_STATE_INTERVAL_MSEC:
		return
	var snap := _sanitize_state(state)
	if snap.is_empty():
		return
	_last_state_msec[sender] = now
	snap["stamp"] = now / 1000.0
	var buf: Array = remote_states.get(sender, [])
	buf.append(snap)
	while buf.size() > STATE_BUFFER:
		buf.pop_front()
	remote_states[sender] = buf

func _sanitize_state(state: Dictionary) -> Dictionary:
	var key := str(state.get("key", ""))
	var edge := str(state.get("edge", ""))
	if key.is_empty() or edge.is_empty() or key.length() > MAX_STATE_STRING_LENGTH or edge.length() > MAX_STATE_STRING_LENGTH:
		return {}
	var numeric_keys := ["x", "y", "rot", "gs", "dws", "rpm"]
	var values := {}
	for key_name in numeric_keys:
		var raw: Variant = state.get(key_name)
		if not (raw is int or raw is float):
			return {}
		var number := float(raw)
		if not is_finite(number):
			return {}
		values[key_name] = number
	if absf(values["x"]) > MAX_POSITION or absf(values["y"]) > MAX_POSITION:
		return {}
	if absf(values["gs"]) > MAX_SPEED or absf(values["dws"]) > MAX_SPEED:
		return {}
	if values["rpm"] < 0.0 or values["rpm"] > MAX_RPM or absf(values["rot"]) > TAU * 4.0:
		return {}
	return {
		"key": key,
		"edge": edge,
		"x": values["x"],
		"y": values["y"],
		"rot": values["rot"],
		"gs": values["gs"],
		"dws": values["dws"],
		"rpm": values["rpm"],
	}

## Чистит снимки мира (на входе/выходе из поездки).
func clear_remote_for_scene() -> void:
	remote_states.clear()
