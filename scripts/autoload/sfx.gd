extends Node
## Звук (autoload "Sfx"). Источник — сэмплы в res://sounds/loops/ и
## res://sounds/one_shots/ (сгенерированные WAV; их легко заменить на «настоящие» CC0-файлы).
## Зацикленные звуки (двигатель/юз/насос) — отдельные плееры; короткие (стук/ссыпка/клик) —
## из небольшого пула. Всё на отдельной шине "SFX" (для громкости/мьюта отдельно от музыки).
##
## Использование: drive/refuel/load зовут Sfx.bind_truck(truck) (и bind_truck(null) на выходе);
## load → Sfx.play("pour"); refuel → Sfx.pump(_filling); truck.gd → Sfx.play("thump") на призе-
## млении; кнопки → Sfx.play("click").

const SFX_BUS := "SFX"
const SETTINGS_PATH := "user://audio.cfg"
const SETTINGS_SECTION := "audio"
const VOLUME_KEY := "sfx_volume"
const POOL := 6  # сколько коротких звуков может звучать одновременно
const SILENT_DB := -48.0
const SOUND_FILES := {
	"engine": "res://sounds/loops/engine.wav",
	"skid": "res://sounds/loops/skid.wav",
	"pump": "res://sounds/loops/pump.wav",
	"thump": "res://sounds/one_shots/thump.wav",
	"pour": "res://sounds/one_shots/pour.wav",
	"click": "res://sounds/one_shots/click.wav",
}
const ONESHOT_DB := {
	"thump": -5.5,
	"pour": -9.0,
	"click": -12.0,
}
const ONESHOT_PITCH_JITTER := {
	"thump": 0.07,
	"pour": 0.16,
	"click": 0.04,
}

var _engine: AudioStreamPlayer = null
var _skid: AudioStreamPlayer = null
var _pump: AudioStreamPlayer = null
var _oneshots: Array[AudioStreamPlayer] = []
var _oneshot_streams: Dictionary = {}
var _next_pool: int = 0
var _pump_requested := false
var _created_bus := false
var _enabled := true
var _volume := 1.0
## Грузовик, чьи обороты/юз озвучиваем (Truck) либо null. Проверяем валидность — сцена с ним
## может быть освобождена раньше, чем кто-то позовёт bind_truck(null).
var _truck: Node = null

func _ready() -> void:
	_load_settings()
	_enabled = DisplayServer.get_name() != "headless"
	if not _enabled:
		set_process(false)
		return
	_ensure_bus()
	_apply_volume()
	_engine = _make_loop("engine", SILENT_DB)
	_skid = _make_loop("skid", SILENT_DB)
	_pump = _make_loop("pump", SILENT_DB)
	for n in ["thump", "pour", "click"]:
		_oneshot_streams[n] = load(str(SOUND_FILES[n]))
	for i in POOL:
		var p := AudioStreamPlayer.new()
		p.bus = SFX_BUS
		add_child(p)
		_oneshots.append(p)

func _exit_tree() -> void:
	if not _enabled:
		return
	_truck = null
	_pump_requested = false
	for p in [_engine, _skid, _pump]:
		_release_player(p)
	for p in _oneshots:
		_release_player(p)
	_oneshots.clear()
	_oneshot_streams.clear()
	if _created_bus:
		var idx := AudioServer.get_bus_index(SFX_BUS)
		if idx != -1:
			AudioServer.remove_bus(idx)

## Создаёт шину SFX (роутится в Master), если её ещё нет.
func _ensure_bus() -> void:
	if AudioServer.get_bus_index(SFX_BUS) != -1:
		return
	var idx := AudioServer.bus_count
	AudioServer.add_bus(idx)
	AudioServer.set_bus_name(idx, SFX_BUS)
	AudioServer.set_bus_send(idx, "Master")
	_created_bus = true

## Зацикленный плеер из WAV (выставляем loop в рантайме — у импортированного WAV это поле).
func _make_loop(_snd: String, db: float) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.bus = SFX_BUS
	p.volume_db = db
	add_child(p)
	return p

## Привязать озвучку к грузовику текущей сцены (null — отвязать и заглушить ход).
func bind_truck(truck: Node) -> void:
	if not _enabled:
		return
	_truck = truck
	if truck == null:
		_stop_loop(_engine)
		_stop_loop(_skid)

func _process(dt: float) -> void:
	if not _enabled:
		return
	_update_pump(dt)
	if _truck == null:
		return
	if not is_instance_valid(_truck):  # сцена с грузовиком уже освобождена
		_truck = null
		_stop_loop(_engine)
		_stop_loop(_skid)
		return
	# Двигатель: высота тона по оборотам, громкость по газу; глохнет без топлива.
	var idle: float = _truck.idle_rpm
	var maxr: float = _truck.max_rpm
	var frac := clampf((_truck.engine_rpm - idle) / maxf(1.0, maxr - idle), 0.0, 1.0)
	var speed_frac := clampf(absf(_truck.ground_speed) / maxf(_truck.max_speed, 1.0), 0.0, 1.0)
	var on := GameState.fuel > 0.0
	var gas := Input.get_action_strength("accelerate")
	var slip_load := clampf(absf(_truck._drive_slip) / maxf(_truck.slip_dust_threshold * 3.0, 1.0), 0.0, 1.0)
	var load := maxf(gas, slip_load * 0.65)
	var engine_needed := on and (load > 0.03 or speed_frac > 0.04)
	if engine_needed and not _engine.playing:
		_play_loop(_engine, "engine")
	if _engine.playing:
		_engine.pitch_scale = lerpf(_engine.pitch_scale, lerpf(0.62, 1.85, pow(frac, 0.82)) + speed_frac * 0.08,
				clampf(dt * 8.0, 0.0, 1.0))
		var engine_db := clampf(lerpf(-23.0, -6.0, load) + frac * 3.0, -24.0, -3.5) if engine_needed else SILENT_DB
		_engine.volume_db = lerpf(_engine.volume_db, engine_db, clampf(dt * 7.0, 0.0, 1.0))
		if not engine_needed and _engine.volume_db < -42.0:
			_stop_loop(_engine)
	# Юз: блокировка тормозом или сильная пробуксовка.
	var skid_amount := 0.0
	if _truck._braking_lock:
		skid_amount = 1.0
	else:
		skid_amount = clampf((absf(_truck._drive_slip) - _truck.slip_dust_threshold)
				/ maxf(_truck.slip_dust_threshold * 3.0, 1.0), 0.0, 1.0)
	if skid_amount > 0.02 and not _skid.playing:
		_play_loop(_skid, "skid")
	_skid.pitch_scale = lerpf(_skid.pitch_scale, lerpf(0.78, 1.22, speed_frac), clampf(dt * 6.0, 0.0, 1.0))
	var skid_db := lerpf(SILENT_DB, -8.0, skid_amount)
	_skid.volume_db = lerpf(_skid.volume_db, skid_db, clampf(dt * 10.0, 0.0, 1.0))
	if skid_amount <= 0.02 and _skid.playing and _skid.volume_db < -42.0:
		_stop_loop(_skid)

## Короткий звук из пула (thump/pour/click).
func play(snd: String) -> void:
	if not _enabled:
		return
	if not _oneshot_streams.has(snd):
		return
	var p := _oneshots[_next_pool]
	_next_pool = (_next_pool + 1) % _oneshots.size()
	p.stream = _oneshot_streams[snd]
	p.bus = SFX_BUS
	p.volume_db = float(ONESHOT_DB.get(snd, -8.0)) + randf_range(-1.5, 1.0)
	var jitter := float(ONESHOT_PITCH_JITTER.get(snd, 0.0))
	p.pitch_scale = randf_range(1.0 - jitter, 1.0 + jitter)
	p.stop()
	p.play()

## Зацикленный звук насоса на заправке (вкл/выкл по удержанию кнопки).
func pump(on: bool) -> void:
	if not _enabled:
		return
	_pump_requested = on

func _update_pump(dt: float) -> void:
	if not _enabled or _pump == null:
		return
	if _pump_requested and not _pump.playing:
		_play_loop(_pump, "pump")
	var target_db := -8.0 if _pump_requested else SILENT_DB
	_pump.volume_db = lerpf(_pump.volume_db, target_db, clampf(dt * 9.0, 0.0, 1.0))
	if not _pump_requested and _pump.playing and _pump.volume_db < -42.0:
		_stop_loop(_pump)

## Громкость шины SFX (0..1). persist=false используется во время перетаскивания ползунка,
## чтобы не записывать конфиг на каждое движение указателя.
func set_volume(v: float, persist := true) -> void:
	_volume = clampf(v, 0.0, 1.0)
	_apply_volume()
	if persist:
		_save_settings()

func get_volume() -> float:
	return _volume

func _apply_volume() -> void:
	if not _enabled:
		return
	var idx := AudioServer.get_bus_index(SFX_BUS)
	if idx != -1:
		var muted := _volume <= 0.001
		AudioServer.set_bus_mute(idx, muted)
		if not muted:
			AudioServer.set_bus_volume_db(idx, linear_to_db(_volume))

func _load_settings() -> void:
	var config := ConfigFile.new()
	if config.load(SETTINGS_PATH) == OK:
		_volume = clampf(float(config.get_value(SETTINGS_SECTION, VOLUME_KEY, 1.0)), 0.0, 1.0)

func _save_settings() -> void:
	var config := ConfigFile.new()
	config.set_value(SETTINGS_SECTION, VOLUME_KEY, _volume)
	var err := config.save(SETTINGS_PATH)
	if err != OK:
		push_warning("Не удалось сохранить громкость: ошибка %d" % err)

func toggle_mute() -> void:
	if not _enabled:
		return
	var idx := AudioServer.get_bus_index(SFX_BUS)
	if idx != -1:
		AudioServer.set_bus_mute(idx, not AudioServer.is_bus_mute(idx))

func _release_player(player: AudioStreamPlayer) -> void:
	if player == null:
		return
	player.stop()
	player.stream = null

func _play_loop(player: AudioStreamPlayer, snd: String) -> void:
	if player == null:
		return
	if not SOUND_FILES.has(snd):
		return
	var st: AudioStream = load(str(SOUND_FILES[snd]))
	if st is AudioStreamWAV:
		st = st.duplicate()
		st.loop_mode = AudioStreamWAV.LOOP_FORWARD
		st.loop_begin = 0
		st.loop_end = st.data.size() / 2  # 16-бит моно: кадров = байт/2
	player.stream = st
	if player.stream != null:
		player.play()

func _stop_loop(player: AudioStreamPlayer) -> void:
	if player == null:
		return
	player.stop()
	player.stream = null
