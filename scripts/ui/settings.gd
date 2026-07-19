extends Control
## Экран настроек: общая громкость игровых звуков и подтверждённый сброс прогресса.

const DIM := Color(0.9, 0.9, 0.9)
const BRIGHT := Color(1.08, 1.08, 1.08)
const VOLUME_ICONS := [
	preload("res://sprites/settings/volume_0.png"),
	preload("res://sprites/settings/volume_1.png"),
	preload("res://sprites/settings/volume_2.png"),
	preload("res://sprites/settings/volume_3.png"),
]

@onready var _volume_icon: TextureRect = $SettingsBackground/SettingsFrame/VolumeControls/VolumeIcon
@onready var _volume_track: TextureRect = $SettingsBackground/SettingsFrame/VolumeControls/VolumeTrack
@onready var _volume_knob: TextureRect = $SettingsBackground/SettingsFrame/VolumeControls/VolumeTrack/VolumeKnob
@onready var _control_button: TextureButton = $SettingsBackground/SettingsFrame/Actions/ControlButton
@onready var _reset_button: TextureButton = $SettingsBackground/SettingsFrame/Actions/ResetButton
@onready var _back_button: TextureButton = $SettingsBackground/BackButton
@onready var _controls_dimmer: ColorRect = $SettingsBackground/ControlsDimmer
@onready var _controls_overlay: TextureRect = $SettingsBackground/ControlsOverlay
@onready var _close_controls_button: TextureButton = $SettingsBackground/ControlsOverlay/CloseButton
@onready var _modal_dimmer: ColorRect = $ModalDimmer
@onready var _reset_dialog: TextureRect = $ResetConfirmDialog
@onready var _cancel_reset_button: TextureButton = $ResetConfirmDialog/CancelResetButton
@onready var _confirm_reset_button: TextureButton = $ResetConfirmDialog/ConfirmResetButton
@onready var _status_label: Label = $StatusLabel

var _volume_dragging := false
var _status_timer: SceneTreeTimer = null

func _ready() -> void:
	_set_controls_visible(false)
	_set_reset_dialog_visible(false)
	_status_label.visible = false
	_wire_button(_control_button, _on_control_pressed)
	_wire_button(_reset_button, _show_reset_confirmation)
	_wire_button(_back_button, _go_back)
	_wire_button(_close_controls_button, _hide_controls)
	_wire_button(_cancel_reset_button, _hide_reset_confirmation)
	_wire_button(_confirm_reset_button, _confirm_reset)
	_volume_track.mouse_filter = Control.MOUSE_FILTER_STOP
	_volume_track.gui_input.connect(_on_volume_input)
	resized.connect(_refresh_volume_visual)
	call_deferred("_refresh_volume_visual")

func _wire_button(button: TextureButton, action: Callable) -> void:
	button.focus_mode = Control.FOCUS_NONE
	button.modulate = DIM
	button.mouse_entered.connect(func() -> void:
		if not button.disabled:
			button.modulate = BRIGHT)
	button.mouse_exited.connect(func() -> void:
		button.modulate = DIM)
	button.pressed.connect(func() -> void:
		Sfx.play("click")
		action.call())

func _on_volume_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if mouse.button_index != MOUSE_BUTTON_LEFT:
			return
		_volume_dragging = mouse.pressed
		_set_volume_from_x(mouse.position.x, not mouse.pressed)
		_volume_track.accept_event()
		return
	if event is InputEventMouseMotion and _volume_dragging:
		_set_volume_from_x((event as InputEventMouseMotion).position.x, false)
		_volume_track.accept_event()
		return
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		_volume_dragging = touch.pressed
		_set_volume_from_x(touch.position.x, not touch.pressed)
		_volume_track.accept_event()
		return
	if event is InputEventScreenDrag and _volume_dragging:
		_set_volume_from_x((event as InputEventScreenDrag).position.x, false)
		_volume_track.accept_event()

func _set_volume_from_x(local_x: float, persist: bool) -> void:
	var value := clampf(local_x / maxf(_volume_track.size.x, 1.0), 0.0, 1.0)
	Sfx.set_volume(value, persist)
	_refresh_volume_visual()

func _refresh_volume_visual() -> void:
	if _volume_track == null or _volume_knob == null or _volume_icon == null:
		return
	var value := Sfx.get_volume()
	var travel := maxf(_volume_track.size.x - _volume_knob.size.x, 0.0)
	_volume_knob.position.x = travel * value
	_volume_knob.position.y = (_volume_track.size.y - _volume_knob.size.y) * 0.5
	var icon_index := 0
	if value > 0.001:
		icon_index = 1 if value <= 0.33 else (2 if value <= 0.66 else 3)
	_volume_icon.texture = VOLUME_ICONS[icon_index]

func _show_reset_confirmation() -> void:
	_set_reset_dialog_visible(true)

func _hide_reset_confirmation() -> void:
	_set_reset_dialog_visible(false)

func _set_reset_dialog_visible(enabled: bool) -> void:
	_modal_dimmer.visible = enabled
	_reset_dialog.visible = enabled

func _confirm_reset() -> void:
	GameState.reset_progress()
	_set_reset_dialog_visible(false)
	_show_status("Прогресс сброшен")

func _on_control_pressed() -> void:
	_set_controls_visible(true)

func _hide_controls() -> void:
	_set_controls_visible(false)

func _set_controls_visible(enabled: bool) -> void:
	_controls_dimmer.visible = enabled
	_controls_overlay.visible = enabled

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and (event as InputEventKey).echo:
		return
	if event.is_action_pressed("back_close"):
		Sfx.play("click")
		if _controls_overlay.visible:
			_hide_controls()
		elif _reset_dialog.visible:
			_hide_reset_confirmation()
		else:
			_go_back()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("confirm") and _reset_dialog.visible:
		Sfx.play("click")
		_confirm_reset()
		get_viewport().set_input_as_handled()

func _show_status(text: String) -> void:
	_status_label.text = text
	_status_label.visible = true
	var timer := get_tree().create_timer(2.0)
	_status_timer = timer
	timer.timeout.connect(func() -> void:
		if _status_timer == timer:
			_status_label.visible = false)

func _go_back() -> void:
	get_tree().change_scene_to_file("res://scenes/ui/menu.tscn")
