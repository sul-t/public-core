extends Node
## Headless regression check for the settings screen, volume icons and confirmed reset.
## Run with an isolated user directory:
## XDG_DATA_HOME=/tmp/truck-sim-settings-test godot --headless --path . res://tests/settings_regression.tscn

func _ready() -> void:
	var settings_scene := load("res://scenes/ui/settings.tscn") as PackedScene
	var settings := settings_scene.instantiate()
	add_child(settings)
	await get_tree().process_frame

	_test_volume_icons(settings)
	_test_controls_overlay(settings)
	_test_reset_confirmation(settings)

	print("settings_regression: OK")
	get_tree().quit()

func _test_volume_icons(settings: Control) -> void:
	var initial_volume := Sfx.get_volume()
	var icon := settings.get_node("SettingsBackground/SettingsFrame/VolumeControls/VolumeIcon") as TextureRect
	var cases := [
		[0.0, "res://sprites/settings/volume_0.png"],
		[0.2, "res://sprites/settings/volume_1.png"],
		[0.5, "res://sprites/settings/volume_2.png"],
		[0.9, "res://sprites/settings/volume_3.png"],
	]
	for test_case in cases:
		Sfx.set_volume(float(test_case[0]), false)
		settings.call("_refresh_volume_visual")
		assert(icon.texture.resource_path == str(test_case[1]))
	Sfx.set_volume(initial_volume, false)

func _test_controls_overlay(settings: Control) -> void:
	var dimmer := settings.get_node("SettingsBackground/ControlsDimmer") as ColorRect
	var overlay := settings.get_node("SettingsBackground/ControlsOverlay") as TextureRect
	assert(not dimmer.visible)
	assert(not overlay.visible)
	settings.call("_on_control_pressed")
	assert(dimmer.visible)
	assert(overlay.visible)
	settings.call("_unhandled_input", _action_event("back_close"))
	assert(not dimmer.visible)
	assert(not overlay.visible)

func _test_reset_confirmation(settings: Control) -> void:
	var dialog := settings.get_node("ResetConfirmDialog") as TextureRect
	var dimmer := settings.get_node("ModalDimmer") as ColorRect
	assert(not dialog.visible)
	assert(not dimmer.visible)

	GameState.money = 9999.0
	GameState.upgrades = {"dodge": {"engine": 3}}
	GameState.route_name = "Заправка"
	GameState.set_cargo_contents({"coal": 1.0})
	GameState.save_game()
	assert(FileAccess.file_exists(GameState.SAVE_PATH))

	settings.call("_show_reset_confirmation")
	assert(dialog.visible)
	assert(dimmer.visible)
	settings.call("_hide_reset_confirmation")
	assert(is_equal_approx(GameState.money, 9999.0))
	assert(FileAccess.file_exists(GameState.SAVE_PATH))

	settings.call("_show_reset_confirmation")
	settings.call("_unhandled_input", _action_event("confirm"))
	assert(not dialog.visible)
	assert(not dimmer.visible)
	assert(is_equal_approx(GameState.money, GameState.START_MONEY))
	assert(GameState.upgrades.is_empty())
	assert(GameState.route_name.is_empty())
	assert(GameState.cargo_contents.is_empty())
	assert(not FileAccess.file_exists(GameState.SAVE_PATH))

func _action_event(action: StringName) -> InputEventAction:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = true
	return event
