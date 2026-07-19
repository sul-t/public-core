extends Node
## Headless regression check: the convoy starts seated on its suspension without a visible drop.
## Run with: XDG_DATA_HOME=/tmp/truck-sim-test godot --headless --path . res://tests/drive_spawn_regression.tscn

func _ready() -> void:
	_test_desktop_input_map()
	GameState.route_from = "Город"
	GameState.route_name = "Заправка"
	GameState.route_length = 5000.0
	GameState.route_hilly = false
	GameState.route_surface = "asphalt"
	GameState.current_node = "Город"
	GameState.selected_truck = "dodge"
	GameState.selected_trailer = "dodge_utility"
	GameState.set_cargo_contents({})
	GameState.fuel = 95.0

	var drive: Node = load("res://scenes/gameplay/drive.tscn").instantiate()
	add_child(drive)
	assert(drive.truck.linear_velocity.is_zero_approx())
	assert(is_zero_approx(drive.truck.angular_velocity))
	assert(drive.trailer.linear_velocity.is_zero_approx())
	assert(is_zero_approx(drive.trailer.angular_velocity))
	var truck_start_y: float = drive.truck.global_position.y
	var trailer_start_y: float = drive.trailer.global_position.y
	await get_tree().physics_frame
	var truck_first_drop: float = drive.truck.global_position.y - truck_start_y
	var trailer_first_drop: float = drive.trailer.global_position.y - trailer_start_y
	for _i in 9:
		await get_tree().physics_frame
	assert(absf(truck_first_drop) < 0.1, "Truck moved on its first frame: %.3f px" % truck_first_drop)
	assert(absf(trailer_first_drop) < 0.1, "Trailer moved on its first frame: %.3f px" % trailer_first_drop)
	assert(absf(drive.truck.global_position.y - truck_start_y) < 1.0)
	assert(absf(drive.trailer.global_position.y - trailer_start_y) < 2.0)
	_test_desktop_drive_controls(drive)
	print("drive_spawn_regression: OK")
	GameState.reset_progress()
	get_tree().quit()

func _test_desktop_input_map() -> void:
	var expected := {
		"accelerate": KEY_D,
		"brake": KEY_A,
		"gear_drive": KEY_X,
		"gear_reverse": KEY_R,
		"gear_park": KEY_P,
		"toggle_awd": KEY_W,
		"context_action": KEY_F,
		"toggle_map": KEY_M,
	}
	for action in expected:
		var events := InputMap.action_get_events(action)
		assert(events.size() == 1, "%s must have exactly one binding" % action)
		var key := events[0] as InputEventKey
		assert(key != null and key.physical_keycode == expected[action], "Wrong key for %s" % action)
	assert(InputMap.event_is_action(_key_event(KEY_ESCAPE), "back_close"))
	assert(InputMap.event_is_action(_key_event(KEY_ENTER), "confirm"))

func _test_desktop_drive_controls(drive: Node) -> void:
	var controls := drive.get("_controls") as DriveControls
	assert(controls != null)
	controls.call("_unhandled_input", _action_event("gear_reverse"))
	assert(drive.truck.drive_mode == Truck.DriveMode.REVERSE)
	controls.call("_unhandled_input", _action_event("gear_park"))
	assert(drive.truck.drive_mode == Truck.DriveMode.PARK)
	controls.call("_unhandled_input", _action_event("gear_drive"))
	assert(drive.truck.drive_mode == Truck.DriveMode.DRIVE)
	var previous_drive_type: String = drive.truck.drive_wheels
	controls.call("_unhandled_input", _action_event("toggle_awd"))
	assert(drive.truck.drive_wheels != previous_drive_type)
	assert(controls.process_mode == Node.PROCESS_MODE_ALWAYS)
	controls.call("_unhandled_input", _action_event("toggle_map"))
	assert(controls.is_drive_map_visible())
	assert(get_tree().paused)
	controls.call("_unhandled_input", _action_event("toggle_map"))
	assert(not controls.is_drive_map_visible())
	assert(not get_tree().paused)

func _action_event(action: StringName) -> InputEventAction:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = true
	return event

func _key_event(keycode: Key) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.pressed = true
	return event
