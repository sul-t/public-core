extends Node
## Headless regression check for keyboard actions that toggle on repeated presses.
## Run with: XDG_DATA_HOME=/tmp/truck-sim-toggle-test godot --headless --path . res://tests/desktop_toggle_regression.tscn

func _ready() -> void:
	GameState.selected_truck = "dodge"
	GameState.selected_trailer = "dodge_utility"
	GameState.set_cargo_contents({})
	GameState.fuel = 20.0
	await _test_loading_toggle()
	await _test_refuel_toggle()
	print("desktop_toggle_regression: OK")
	GameState.reset_progress()
	get_tree().quit()

func _test_loading_toggle() -> void:
	var loading := (load("res://scenes/gameplay/load.tscn") as PackedScene).instantiate()
	add_child(loading)
	await get_tree().process_frame
	var button := loading.get_node("HUD/LoadButton") as TextureButton
	button.visible = true
	loading.call("_unhandled_input", _action_event("context_action"))
	assert(bool(loading.get("_load_keyboard_active")))
	loading.call("_unhandled_input", _action_event("context_action"))
	assert(not bool(loading.get("_load_keyboard_active")))
	loading.queue_free()
	await get_tree().process_frame

func _test_refuel_toggle() -> void:
	var refuel := (load("res://scenes/gameplay/refuel.tscn") as PackedScene).instantiate()
	add_child(refuel)
	await get_tree().process_frame
	var button := refuel.get("_refuel_btn") as Button
	button.visible = true
	refuel.call("_unhandled_input", _action_event("context_action"))
	assert(bool(refuel.get("_refuel_keyboard_active")))
	refuel.call("_unhandled_input", _action_event("context_action"))
	assert(not bool(refuel.get("_refuel_keyboard_active")))
	refuel.queue_free()
	await get_tree().process_frame

func _action_event(action: StringName) -> InputEventAction:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = true
	return event
