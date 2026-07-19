extends Node
## Headless regression check: restored bulk cargo remains loose and can fall out of the bed.
## Run with: XDG_DATA_HOME=/tmp/truck-sim-test godot --headless --path . res://tests/cargo_spawn_regression.tscn

func _ready() -> void:
	GameState.route_from = "Город"
	GameState.route_name = "Заправка"
	GameState.route_length = 5000.0
	GameState.route_hilly = false
	GameState.route_surface = "asphalt"
	GameState.current_node = "Город"
	GameState.selected_truck = "dodge"
	GameState.selected_trailer = "dodge_utility"
	GameState.cargo_target = "truck"
	GameState.set_cargo_contents({"coal": 8.0}, "truck")
	GameState.fuel = 95.0

	var drive: Node = load("res://scenes/gameplay/drive.tscn").instantiate()
	add_child(drive)
	assert(drive.truck.linear_velocity.is_zero_approx())
	assert(is_zero_approx(drive.truck.angular_velocity))
	assert(drive.cargo != null)
	assert(is_equal_approx(drive.cargo.total_tons_on_board(), 8.0))
	assert(drive.cargo._crates.size() == 32)
	for crate: RigidBody2D in drive.cargo._crates:
		assert(not crate.freeze, "Restored cargo piece must not be frozen")
		assert(crate.get_parent() == drive.cargo, "Cargo piece must not be attached to the truck")
		assert(crate.linear_velocity.is_zero_approx(), "Cargo piece must start without inertia")
		assert(is_zero_approx(crate.angular_velocity), "Cargo piece must not start rotating")

	# Имитируем выпадение одного куска за задний борт и убеждаемся, что он реально теряется.
	var fallen_piece: RigidBody2D = drive.cargo._crates[0]
	fallen_piece.global_position = drive.cargo._truck.to_global(Vector2(-200.0, 0.0))
	drive.cargo._physics_process(0.0)
	assert(fallen_piece.get_meta("lost"), "Piece outside the bed must be marked as lost")
	assert(drive.cargo.total_tons_on_board() < 8.0, "Lost cargo must reduce carried tons")

	GameState.set_cargo_contents({"iron_ore": 29.7}, "trailer")
	GameState.fuel = 95.0
	var trailer_drive: Node = load("res://scenes/gameplay/drive.tscn").instantiate()
	add_child(trailer_drive)
	assert(trailer_drive.truck.linear_velocity.is_zero_approx())
	assert(trailer_drive.trailer.linear_velocity.is_zero_approx())
	assert(trailer_drive.cargo != null)
	assert(trailer_drive.cargo._crates.size() == 99)
	for crate: RigidBody2D in trailer_drive.cargo._crates:
		assert(not crate.freeze, "Trailer cargo piece must not be frozen")
		assert(crate.get_child_count() >= 2, "Every physical piece must have collision and visuals")
		assert(crate.linear_velocity.is_zero_approx(), "Trailer cargo must start without inertia")

	# Сохранённая после погрузки насыпь восстанавливается на прежних локальных координатах,
	# а не строится высокой сеткой над кузовом.
	var saved_layout: Array[Dictionary] = []
	for row in 2:
		for col in 5:
			saved_layout.append({
				"kind": "coal",
				"x": -230.0 + float(col) * 20.0,
				"y": -24.0 - float(row) * 15.0,
				"rotation": float(col - row) * 0.08,
			})
	GameState.set_cargo_state({"coal": 2.5}, "trailer", saved_layout)
	var layout_drive: Node = load("res://scenes/gameplay/drive.tscn").instantiate()
	add_child(layout_drive)
	assert(layout_drive.cargo._crates.size() == saved_layout.size())
	for i in saved_layout.size():
		var local_pos: Vector2 = layout_drive.cargo._truck.to_local(
			(layout_drive.cargo._crates[i] as RigidBody2D).global_position
		)
		assert(local_pos.distance_to(Vector2(
			float(saved_layout[i]["x"]),
			float(saved_layout[i]["y"])
		)) < 0.01)
	print("cargo_spawn_regression: OK")
	GameState.reset_progress()
	get_tree().quit()
