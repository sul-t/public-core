extends Node
## Headless regression check for cargo-unit migration and the production-chain balance.
## Run with: XDG_DATA_HOME=/tmp/truck-sim-test godot --headless --path . res://tests/cargo_tons_regression.tscn

func _ready() -> void:
	_test_legacy_save_migration()
	_test_cargo_layout_save()
	_test_production_chain_balance()
	print("cargo_tons_regression: OK")
	get_tree().quit()

func _test_legacy_save_migration() -> void:
	var legacy_save := {
		"cargo_contents": {"coal": 10},
		"cargo_target": "truck",
		"node_stock": {"Металлургический завод": {"iron_ore": 6}},
		"available_jobs": [{
			"id": 1,
			"kind": "steel",
			"count": 1,
			"from": "Металлургический завод",
			"to": "Город",
			"reward": 50,
		}],
	}
	var save := FileAccess.open(GameState.SAVE_PATH, FileAccess.WRITE)
	assert(save != null)
	save.store_string(JSON.stringify(legacy_save))
	save.close()
	GameState.load_game()
	assert(is_equal_approx(GameState.cargo_tons_of("coal"), 2.5))
	assert(is_equal_approx(GameState.node_stock_tons("Металлургический завод", "iron_ore"), 1.8))
	assert(is_equal_approx(float(GameState.available_jobs[0].get("tons", 0.0)), 0.4))
	assert(not GameState.available_jobs[0].has("count"))

func _test_cargo_layout_save() -> void:
	var layout: Array[Dictionary] = [
		{"kind": "coal", "x": -20.0, "y": -30.0, "rotation": 0.2},
		{"kind": "coal", "x": 2.0, "y": -29.0, "rotation": -0.1},
	]
	GameState.set_cargo_state({"coal": 0.5}, "truck", layout)
	GameState.save_game()
	GameState.cargo_layout = []
	GameState.load_game()
	assert(GameState.cargo_layout.size() == 2)
	assert(is_equal_approx(float(GameState.cargo_layout[0]["x"]), -20.0))
	assert(is_equal_approx(float(GameState.cargo_layout[1]["rotation"]), -0.1))

func _test_production_chain_balance() -> void:
	const PLANT := "Металлургический завод"
	const CITY := "Город"
	var recipe := {
		"inputs": {"coal": 2.5, "iron_ore": 1.8},
		"output": "steel",
		"output_tons": 0.4,
	}
	GameState.money = 0.0
	GameState.node_stock = {}
	GameState.active_job = {}
	GameState.available_jobs = []

	GameState.set_cargo_contents({"coal": 2.5})
	assert(is_equal_approx(GameState.deliver_to_node(PLANT, "coal", 2.5, 80.0, recipe), 200.0))
	GameState.set_cargo_contents({"iron_ore": 1.8})
	assert(is_equal_approx(GameState.deliver_to_node(PLANT, "iron_ore", 1.8, 35.0 / 0.3, recipe), 210.0))
	assert(is_equal_approx(GameState.node_stock_tons(PLANT, "steel"), 0.4))
	assert(is_equal_approx(GameState.node_stock_tons(PLANT, "coal"), 0.0))
	assert(is_equal_approx(GameState.node_stock_tons(PLANT, "iron_ore"), 0.0))

	GameState.set_cargo_contents({"steel": 0.4})
	assert(is_equal_approx(GameState.deliver_to_node(CITY, "steel", 0.4, 1475.0), 590.0))
	assert(is_equal_approx(GameState.money, 1000.0))
	GameState.reset_progress()
