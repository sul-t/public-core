extends Node
## Headless regression check for both route-boundary signs.
## Run with: XDG_DATA_HOME=/tmp/truck-sim-test godot --headless --path . res://tests/route_signs_regression.tscn

func _ready() -> void:
	_configure_route()
	var start_drive: Node = _new_drive()
	_assert_endpoint_layout(start_drive)
	start_drive.start_trigger.body_entered.emit(start_drive.truck)
	assert(GameState.current_node == "Город")
	assert(start_drive._arrived)

	_configure_route()
	var end_drive: Node = _new_drive()
	end_drive.end_trigger.body_entered.emit(end_drive.truck)
	assert(GameState.current_node == "Заправка")
	assert(end_drive._arrived)

	print("route_signs_regression: OK")
	get_tree().quit()

func _configure_route() -> void:
	GameState.route_from = "Город"
	GameState.route_name = "Заправка"
	GameState.route_length = 1200.0
	GameState.route_hilly = false
	GameState.route_surface = "asphalt"
	GameState.current_node = "Город"

func _new_drive() -> Node:
	var drive: Node = load("res://scenes/gameplay/drive.tscn").instantiate()
	add_child(drive)
	return drive

func _assert_endpoint_layout(drive: Node) -> void:
	assert(is_equal_approx(drive.truck.position.x, 320.0))
	assert(is_equal_approx(drive.start_trigger.position.x, 0.0))
	assert(is_equal_approx(drive.end_trigger.position.x, 780.0))
	assert(drive.get_node_or_null("HUD/ArrivalPanel") == null)
