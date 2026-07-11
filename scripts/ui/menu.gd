extends Control
## Главное меню игры. Узлы (фон, заголовок, кнопки) лежат в menu.tscn — их можно двигать
## в редакторе. Скрипт только подключает поведение кнопок: действие + клик-звук + подсветка
## при наведении и «вдавливание» при нажатии.
## Рабочие три: «Одиночная игра» → гараж, «Сетевая игра» → network_menu, «Выход» → выход.
## «Настройки» — пока заглушка («в разработке»).

const DIM := Color(0.86, 0.86, 0.86)   # обычное состояние кнопки
const BRIGHT := Color(1.1, 1.1, 1.1)   # при наведении

var _status: Label = null
var _status_timer: SceneTreeTimer = null

func _ready() -> void:
	# Узлы ищем по имени рекурсивно — можно свободно перетаскивать их в редакторе
	# (хоть под CanvasLayer), лишь бы имена не меняли.
	_status = find_child("WarningDeveloping", true, false) as Label
	if _status == null:
		_status = find_child("StatusLabel", true, false) as Label
	if _status != null:
		_status.text = ""
		_status.visible = false
		SafeArea.track(_status, SafeArea.BOTTOM, 8.0)
	_wire(find_child("SinglePlayerButton", true, false), _on_single)
	_wire(find_child("MultiplayerButton", true, false), _on_network)
	_wire(find_child("SettingsButton", true, false), _on_settings)
	_wire(find_child("ExitButton", true, false), _on_quit)

## Подключает к кнопке-картинке действие и визуальную обратную связь.
func _wire(node: Node, action: Callable) -> void:
	var btn := node as TextureButton
	if btn == null:
		push_warning("menu.gd: TextureButton не найден — проверь имена и типы узлов в menu.tscn")
		return
	btn.modulate = DIM
	btn.mouse_entered.connect(func() -> void: btn.modulate = BRIGHT)
	btn.mouse_exited.connect(func() -> void: btn.modulate = DIM)
	btn.pressed.connect(func() -> void: Sfx.play("click"))
	btn.pressed.connect(action)

# ── Действия кнопок ───────────────────────────────────────────────────────────────
func _on_single() -> void:
	get_tree().change_scene_to_file("res://scenes/ui/garage.tscn")

func _on_quit() -> void:
	get_tree().quit()

func _on_network() -> void:
	get_tree().change_scene_to_file("res://scenes/ui/network_menu.tscn")

func _on_settings() -> void:
	_show_wip("Настройки")

## Заглушка для ещё не готовых кнопок: показать «в разработке» на пару секунд.
func _show_wip(name: String) -> void:
	if _status == null:
		push_warning("menu.gd: WarningDeveloping label не найден — некуда вывести заглушку")
		return
	_status.text = "%s — в разработке" % name
	_status.visible = true
	_status_timer = get_tree().create_timer(2.0)
	_status_timer.timeout.connect(func() -> void:
		# Прячем, только если за это время не нажали другую заглушку (таймер не сменился).
		if _status_timer != null and _status_timer.time_left <= 0.0:
			_status.visible = false)
