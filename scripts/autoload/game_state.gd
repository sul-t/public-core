extends Node
## Глобальное состояние между сценами (autoload "GameState").

## Имя выбранной точки назначения (куда едем сейчас).
var route_name: String = ""
## Длина дороги до точки, пиксели (0 — маршрут ещё не выбран).
var route_length: float = 0.0
## Холмистый ли маршрут (генерируем рельеф в поездке) или плоский.
var route_hilly: bool = false
## Тип дороги маршрута: "asphalt"/"mud"/"snow"/"sand". Задаёт базовое покрытие
## всей поездки (вариации — внутри типа). По умолчанию асфальт.
var route_surface: String = "asphalt"
## Текущий прогресс по активному рейсу, когда карта открывается поверх поездки.
## Транзитное значение для справочной карты, не сохраняется.
var route_progress_x: float = 0.0
## Карта открыта как справочник из поездки: без стрелок выбора маршрута и игровых действий.
var map_view_only: bool = false
## Текущая точка на карте, где находится игрок. По умолчанию — город-хаб.
var current_node: String = "Город"
## Точка, ОТКУДА начат текущий маршрут (задаётся на карте при выборе стрелки). Нужна только
## для сетевого матчинга «едем один отрезок в ту же сторону» (route_key); не сохраняется.
var route_from: String = ""
## Параметры запускаемой погрузки (задаются на карте в диалоге точки перед входом в load.tscn;
## транзитные, не сохраняются). load_commodity — что грузим (id из Commodities); load_cap — лимит
## в тоннах (-1 = без лимита, как сырьевые источники; у продукта = склад точки); load_node —
## точка-источник (с её склада списываем продукт при возврате, см. load.gd).
var load_commodity: String = "coal"
var load_cap: float = -1.0
var load_node: String = ""

## Ключ маршрута для сетевого матчинга: "<откуда>><куда>" (направленный). Два игрока видят
## друг друга в поездке только при равных ключах — тогда детерминированный террейн и кадр
## координат совпадают (см. network_manager.gd / drive_net_sync.gd).
func route_key() -> String:
	return "%s>%s" % [route_from, route_name]

## Ненаправленный ключ ОТРЕЗКА (дороги): отсортированная пара точек "a|b", одинаковая в обе
## стороны. По нему выбираем один ресурс/профиль дороги для обоих направлений.
func route_edge_key() -> String:
	if route_from <= route_name:
		return "%s|%s" % [route_from, route_name]
	return "%s|%s" % [route_name, route_from]

## Выбранная в гараже техника (id из VehicleDB.TRUCKS / TRAILERS).
## Значения по умолчанию — чтобы поездка работала и без захода в гараж.
var selected_truck: String = "dodge"
## id прицепа или "" (если у машины свой кузов либо прицеп не выбран).
var selected_trailer: String = ""

## Одноразовый флаг: гараж уже показывали при старте — карта больше не редиректит в него.
var garage_shown: bool = false

## Содержимое кузова/прицепа в тоннах: {commodity_id: tons}. Несколько материалов могут
## ехать одновременно; точка разгружает только те товары, которые принимает.
var cargo_contents: Dictionary = {}
## Где лежит весь текущий груз: "truck" или "trailer".
var cargo_target: String = "truck"
## Локальная раскладка физических кусков относительно кузова/прицепа.
## Сохраняется между сценами, чтобы на старте поездки насыпь не строилась башней заново.
var cargo_layout: Array[Dictionary] = []

func cargo_tons_of(commodity: String) -> float:
	return float(cargo_contents.get(commodity, 0.0))

func cargo_total_tons() -> float:
	var total := 0.0
	for commodity in cargo_contents:
		total += float(cargo_contents[commodity])
	return _clean_tons(total)

func cargo_summary(contents: Dictionary) -> String:
	var ids: Array = contents.keys()
	ids.sort()
	var parts := PackedStringArray()
	for commodity in ids:
		var tons := float(contents[commodity])
		if tons > 0.0 and Commodities.has(str(commodity)):
			parts.append("%s — %s" % [Commodities.name_of(str(commodity)), Commodities.format_tons(tons)])
	return ", ".join(parts) if not parts.is_empty() else "Пусто"

func set_cargo_contents(contents: Dictionary, target := "") -> void:
	cargo_contents = _sanitize_cargo_contents(contents)
	cargo_layout = []
	if target != "":
		cargo_target = str(target)
	if cargo_contents.is_empty():
		cargo_target = "truck"

func set_cargo_state(contents: Dictionary, target: String, layout: Array) -> void:
	cargo_contents = _sanitize_cargo_contents(contents)
	cargo_target = target if target == "truck" or target == "trailer" else "truck"
	cargo_layout = _sanitize_cargo_layout(layout)
	if cargo_contents.is_empty():
		cargo_target = "truck"
		cargo_layout = []

func add_cargo_tons(commodity: String, tons: float) -> float:
	if not Commodities.has(commodity) or tons <= 0.0:
		return 0.0
	cargo_contents[commodity] = _clean_tons(cargo_tons_of(commodity) + tons)
	return _clean_tons(tons)

func remove_cargo_tons(commodity: String, tons: float) -> float:
	var removed := minf(maxf(tons, 0.0), cargo_tons_of(commodity))
	if removed <= 0.0:
		return 0.0
	var remaining := _clean_tons(cargo_tons_of(commodity) - removed)
	if remaining > 0.0:
		cargo_contents[commodity] = remaining
	else:
		cargo_contents.erase(commodity)
	var keep_count := Commodities.items_for_tons(commodity, remaining)
	var kept := 0
	var trimmed_layout: Array[Dictionary] = []
	for entry in cargo_layout:
		if str(entry.get("kind", "")) != commodity:
			trimmed_layout.append(entry)
		elif kept < keep_count:
			trimmed_layout.append(entry)
			kept += 1
	cargo_layout = trimmed_layout
	if cargo_contents.is_empty():
		cargo_target = "truck"
		cargo_layout = []
	return _clean_tons(removed)

## Сбрасывает весь загруженный груз (после смены техники или полного опустошения).
func clear_cargo() -> void:
	cargo_contents = {}
	cargo_target = "truck"
	cargo_layout = []

# ── Склады точек и переработка ─────────────────────────────────────────────────
## Запас товаров на точках в тоннах: { имя_точки: { commodity: tons } }. Металлургический завод
## копит доставленное сырьё и варит из него продукт; продукт лежит на складе той же точки и
## грузится оттуда (см. map.gd / load.gd). Сохраняется (долговременный прогресс).
var node_stock: Dictionary = {}

## Сколько тонн товара на складе точки (0, если записи нет).
func node_stock_tons(node: String, commodity: String) -> float:
	return float((node_stock.get(node, {}) as Dictionary).get(commodity, 0.0))

## Меняет запас товара на складе точки на delta (не опускается ниже 0).
func _add_node_stock_tons(node: String, commodity: String, delta_tons: float) -> void:
	if not node_stock.has(node):
		node_stock[node] = {}
	var current := float((node_stock[node] as Dictionary).get(commodity, 0.0))
	var result := _clean_tons(maxf(current + delta_tons, 0.0))
	if result > 0.0:
		node_stock[node][commodity] = result
	else:
		(node_stock[node] as Dictionary).erase(commodity)

## Переработка: пока на складе хватает на партию (все inputs рецепта), списывает входы и
## добавляет output_tons продукта. Накопительно — продукт копится, пока есть сырьё.
func process_node_recipe(node: String, recipe: Dictionary) -> void:
	if recipe.is_empty():
		return
	var inputs: Dictionary = recipe.get("inputs", {})
	var output: String = str(recipe.get("output", ""))
	var output_tons := float(recipe.get("output_tons", 0.0))
	if output == "" or output_tons <= 0.0 or inputs.is_empty():
		return
	while _recipe_ready(node, inputs):
		for ing in inputs:
			_add_node_stock_tons(node, str(ing), -float(inputs[ing]))
		_add_node_stock_tons(node, output, output_tons)

func _recipe_ready(node: String, inputs: Dictionary) -> bool:
	for ing in inputs:
		if node_stock_tons(node, str(ing)) + 0.0001 < float(inputs[ing]):
			return false
	return true

## Отгрузка везомого товара на точке: оплата tons·price_per_ton; сырьё рецепта ложится
## на её склад и запускает переработку; иначе товар просто продаётся (финальный покупатель).
## Заодно закрывает совпавший активный заказ. Сбрасывает груз и сохраняется. Возвращает выручку.
func deliver_to_node(node: String, commodity: String, tons: float, price_per_ton: float, recipe := {}) -> float:
	var delivered := minf(maxf(tons, 0.0), cargo_tons_of(commodity))
	if delivered <= 0.0:
		return 0.0
	var revenue := delivered * price_per_ton
	money += revenue
	# Сырьё для переработки — на склад точки; затем варим продукт.
	if not recipe.is_empty() and (recipe.get("inputs", {}) as Dictionary).has(commodity):
		_add_node_stock_tons(node, commodity, delivered)
		process_node_recipe(node, recipe)
	# Закрытие активного заказа (если довезли нужное в нужную точку в нужном объёме).
	if has_active_job() and str(active_job.get("kind", "")) == commodity \
			and str(active_job.get("to", "")) == node \
			and delivered + 0.0001 >= float(active_job.get("tons", 0.0)):
		money += float(int(active_job.get("reward", 0)))
		complete_active_job()
	remove_cargo_tons(commodity, delivered)
	save_game()
	return revenue

# ── Заказы на доставку (контракты) ─────────────────────────────────────────────
## Доступные на карте заказы и принятый сейчас (один за раз; {} = нет). Заказ:
## {id:int, kind:"coal", tons:float, from:String, to:String, reward:int}. Генерирует карта
## (map.gd, ей известен граф), оплата — на точке назначения (drive.gd._arrive). Сохраняются.
var available_jobs: Array = []
var active_job: Dictionary = {}

func has_active_job() -> bool:
	return not active_job.is_empty()

## Принять заказ: делаем его активным и убираем из доступных.
func accept_job(job: Dictionary) -> void:
	active_job = _sanitize_job(job)
	var jid := int(job.get("id", -1))
	available_jobs = available_jobs.filter(func(j: Dictionary) -> bool: return int(j.get("id", -2)) != jid)
	save_game()

## Завершить активный заказ (после оплаты на точке назначения).
func complete_active_job() -> void:
	active_job = {}
	save_game()

## Текущий запас топлива (единицы). −1 = ещё не инициализировано (зальётся под завязку
## при первом использовании). Сохраняется между сценами и убывает в поездке.
var fuel: float = -1.0

# ── Экономика ─────────────────────────────────────────────────────────────────────
## Базовая единица баланса: полная производственная партия
## (2.5 т угля + 1.8 т руды + 0.4 т стали) приносит суммарно 1 N.
const ECONOMY_UNIT := 1000
## Стартовый баланс игрока (₽): запас почти на две полные заправки Dodge.
const START_MONEY := 1500.0
## Цена топлива на заправке (₽ за единицу). Полный бак Dodge стоит 760 ₽ — меньше 1 N.
const FUEL_PRICE := 8.0
## Аварийная доставка топлива в пути вдвое дороже обычной заправки: полный бак Dodge
## стоит 1520 ₽ вместо 760 ₽. Ошибка лишает игрока раннего апгрейда, но не ломает прогрессию.
const ROADSIDE_FUEL_MULTIPLIER := 2.0
## Базовая ставка за одну ДОСТАВЛЕННУЮ тонну. Множится на длину рейса (в «км» = px/1000)
## и на сложность покрытия (Surface.pay_factor) — дальние и трудные рейсы выгоднее.
const PAY_PER_TON := 11.25
## Эквивалент прежней ставки для угля: 4 ₽ за физический элемент массой 0.25 т.
const PAY_PER_COAL_TON := 16.0

## Деньги игрока (₽). Тратятся на топливо, начисляются за доставленный груз.
## Потеря груза НЕ штрафуется — за потерянную массу просто не платят (см. delivery_pay).
var money: float = START_MONEY

## Оплата за доставку: ставка за тонну × доставленные тонны × длина(км) × сложность покрытия.
## Возвращает 0, если ничего не довезли (без штрафа за потерю).
func delivery_pay(delivered_tons: float, length_px: float, surface: String, hilly: bool, rate := PAY_PER_TON) -> int:
	if delivered_tons <= 0.0:
		return 0
	var dist_km := maxf(length_px / 1000.0, 1.0)
	var diff := Surface.pay_factor(Surface.base_of(surface))
	if hilly:
		diff += 0.3
	return int(round(rate * delivered_tons * dist_km * diff))

## Стоимость заправки на `units` единиц топлива (₽).
func fuel_cost(units: float) -> float:
	return units * FUEL_PRICE

## Цена единицы топлива при аварийной дозаправке в пути.
func roadside_fuel_price() -> float:
	return FUEL_PRICE * ROADSIDE_FUEL_MULTIPLIER

## Покупает аварийное топливо до полного бака либо на все доступные деньги.
## Возвращает фактически купленные units и cost — UI показывает именно эти значения.
func buy_roadside_fuel() -> Dictionary:
	ensure_fuel()
	var capacity := float(effective_truck(selected_truck).get("fuel_capacity", 60.0))
	var missing := maxf(capacity - fuel, 0.0)
	var price := roadside_fuel_price()
	var units := minf(missing, maxf(money, 0.0) / price)
	var cost := units * price
	if units <= 0.0:
		return {"units": 0.0, "cost": 0.0, "price": price}
	fuel = minf(fuel + units, capacity)
	# При частичной заправке тратим весь остаток; убираем погрешность float около нуля.
	money = 0.0 if cost >= money - 0.001 else money - cost
	save_game()
	return {"units": units, "cost": cost, "price": price}

## Гарантирует, что топливо инициализировано (полный бак выбранной техники).
func ensure_fuel() -> void:
	_validate_vehicle_selection()
	if fuel < 0.0:
		fuel = float(effective_truck(selected_truck).get("fuel_capacity", 60.0))

# ── Прокачка техники ────────────────────────────────────────────────────────────
## Категории прокачки: id -> {name, stat (ключ ходового параметра в VehicleDB),
## per_level (прибавка статы за уровень, доля), max_level, hint}. Каждый уровень множит
## базовую стату на (1 + per_level·уровень).
## `base_cost` — цена ПЕРВОГО уровня; каждый следующий дороже (см. upgrade_cost):
## уровень L→L+1 стоит base_cost·(L+1). После полного производственного круга игрок
## может заправиться и купить один первый уровень либо отложить доход на будущую машину.
const UPGRADES := {
	"engine": {"name": "Двигатель", "stat": "acceleration", "per_level": 0.09, "max_level": 5, "base_cost": 2200, "hint": "тяга / разгон"},
	"speed": {"name": "Трансмиссия", "stat": "max_speed", "per_level": 0.06, "max_level": 5, "base_cost": 1800, "hint": "максималка"},
	"tank": {"name": "Бак", "stat": "fuel_capacity", "per_level": 0.15, "max_level": 5, "base_cost": 1600, "hint": "запас хода"},
}

## Купленные уровни прокачки: { truck_id: { upgrade_id: level } }. Нет записи = уровень 0.
var upgrades: Dictionary = {}

## Текущий уровень прокачки данной категории у машины (0, если не качали).
func upgrade_level(truck_id: String, up_id: String) -> int:
	return int((upgrades.get(truck_id, {}) as Dictionary).get(up_id, 0))

## Достигнут ли максимум уровней этой категории.
func upgrade_maxed(truck_id: String, up_id: String) -> bool:
	return upgrade_level(truck_id, up_id) >= int(UPGRADES[up_id]["max_level"])

## Цена следующего уровня (₽): base_cost·(текущий уровень + 1) — каждый уровень дороже.
## На максимуме цены нет (0) — там покупка всё равно заблокирована (см. can_buy_upgrade).
func upgrade_cost(truck_id: String, up_id: String) -> int:
	if not UPGRADES.has(up_id) or upgrade_maxed(truck_id, up_id):
		return 0
	return int(UPGRADES[up_id]["base_cost"]) * (upgrade_level(truck_id, up_id) + 1)

## Можно ли купить следующий уровень: есть куда качать и хватает денег (сейчас цена 0).
func can_buy_upgrade(truck_id: String, up_id: String) -> bool:
	if not UPGRADES.has(up_id) or upgrade_maxed(truck_id, up_id):
		return false
	return money >= float(upgrade_cost(truck_id, up_id))

## Покупает следующий уровень прокачки. Списывает цену (сейчас 0) и повышает уровень.
## Возвращает true при успехе. Прокачка бака сразу доливает топливо до нового объёма.
func buy_upgrade(truck_id: String, up_id: String) -> bool:
	if not can_buy_upgrade(truck_id, up_id):
		return false
	money -= float(upgrade_cost(truck_id, up_id))
	if not upgrades.has(truck_id):
		upgrades[truck_id] = {}
	var next_level := mini(upgrade_level(truck_id, up_id) + 1, int(UPGRADES[up_id]["max_level"]))
	upgrades[truck_id][up_id] = next_level
	# Прокачали бак выбранной машины — доливаем до нового объёма (приятный бонус, без оплаты топлива).
	if up_id == "tank" and truck_id == selected_truck:
		fuel = float(effective_truck(truck_id).get("fuel_capacity", fuel))
	save_game()
	return true

## Множитель статы от всех уровней категории (1.0 = без прокачки).
func _upgrade_multiplier(truck_id: String, up_id: String) -> float:
	return 1.0 + float(UPGRADES[up_id]["per_level"]) * float(upgrade_level(truck_id, up_id))

## Ходовые параметры машины С УЧЁТОМ прокачки (копия словаря VehicleDB с увеличенными
## статами). Все потребители ходовых параметров (физика, баки, сводка в гараже) читают
## через неё, чтобы прокачка применялась единообразно. Базовый словарь VehicleDB не меняется.
func effective_truck(truck_id: String) -> Dictionary:
	var data: Dictionary = VehicleDB.get_truck(truck_id).duplicate(true)
	for up_id in UPGRADES:
		var stat: String = UPGRADES[up_id]["stat"]
		if data.has(stat):
			data[stat] = float(data[stat]) * _upgrade_multiplier(truck_id, up_id)
	return data

# ── Сохранение прогресса ───────────────────────────────────────────────────────
## Файл сохранения (в каталоге пользователя Godot — user://). Автосейв при действиях,
## меняющих прогресс (см. вызовы save_game() в гараже/прицепе/поездке/заправке/погрузке).
const SAVE_PATH := "user://save.json"
## v2 переводит cargo_contents, node_stock и объём заказов с физических элементов на тонны.
const SAVE_VERSION := 2
const LEGACY_NODE_RENAMES := {"Печь": "Металлургический завод"}

## Загружаем прогресс при старте игры (autoload готов до первой сцены).
func _ready() -> void:
	load_game()

## Сохраняет долговременный прогресс: деньги, выбранная техника, прокачка, топливо,
## позиция на карте и загруженный груз. Маршрут НЕ сохраняем — он временный (задаётся при
## выборе на карте). Пишет JSON в SAVE_PATH.
func save_game() -> void:
	var data := {
		"save_version": SAVE_VERSION,
		"money": money,
		"selected_truck": selected_truck,
		"selected_trailer": selected_trailer,
		"upgrades": upgrades,
		"fuel": fuel,
		"current_node": current_node,
		"garage_shown": garage_shown,
		"cargo_contents": cargo_contents,
		"cargo_target": cargo_target,
		"cargo_layout": cargo_layout,
		"node_stock": node_stock,
		"available_jobs": available_jobs,
		"active_job": active_job,
	}
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f == null:
		push_warning("Не удалось сохранить прогресс: ошибка %d" % FileAccess.get_open_error())
		return
	f.store_string(JSON.stringify(data, "\t"))
	f.close()

## Загружает прогресс из SAVE_PATH (если файл есть). Битые/отсутствующие поля игнорируются —
## остаются стартовые значения, поэтому старые/повреждённые сейвы не ломают запуск.
func load_game() -> void:
	if not FileAccess.file_exists(SAVE_PATH):
		return
	var f := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if f == null:
		return
	var text := f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var d: Dictionary = parsed
	var saved_version := int(d.get("save_version", 1))
	var legacy_item_units := saved_version < SAVE_VERSION
	money = float(d.get("money", money))
	selected_truck = str(d.get("selected_truck", selected_truck))
	selected_trailer = str(d.get("selected_trailer", selected_trailer))
	fuel = float(d.get("fuel", fuel))
	current_node = _migrate_node_name(str(d.get("current_node", current_node)))
	garage_shown = bool(d.get("garage_shown", garage_shown))
	# v2 хранит тонны. v1 хранил число физических элементов — умножаем его на массу товара.
	var saved_contents: Variant = d.get("cargo_contents", {})
	if typeof(saved_contents) == TYPE_DICTIONARY:
		cargo_contents = _sanitize_cargo_contents(saved_contents, legacy_item_units)
	else:
		cargo_contents = {}
	if cargo_contents.is_empty():
		var legacy_kind := str(d.get("cargo_kind", ""))
		var legacy_count := int(d.get("cargo_count", 0))
		if Commodities.has(legacy_kind) and legacy_count > 0:
			cargo_contents[legacy_kind] = Commodities.tons_for_items(legacy_kind, legacy_count)
	cargo_target = str(d.get("cargo_target", cargo_target))
	var saved_layout: Variant = d.get("cargo_layout", [])
	cargo_layout = _sanitize_cargo_layout(saved_layout) if typeof(saved_layout) == TYPE_ARRAY else []
	# Склады точек { точка: { товар: тонны } }; старые количества элементов также мигрируем.
	node_stock = {}
	var ns: Variant = d.get("node_stock", {})
	if typeof(ns) == TYPE_DICTIONARY:
		for nd in ns:
			var node_name := _migrate_node_name(str(nd))
			var per: Dictionary = node_stock.get(node_name, {})
			if typeof(ns[nd]) == TYPE_DICTIONARY:
				for com in ns[nd]:
					var commodity := str(com)
					if not Commodities.has(commodity):
						continue
					var tons := _stored_cargo_tons(commodity, ns[nd][com], legacy_item_units)
					if tons > 0.0:
						per[commodity] = _clean_tons(float(per.get(commodity, 0.0)) + tons)
			node_stock[node_name] = per
	# Заказы v1 с полем count мигрируют в поле tons внутри _sanitize_job.
	available_jobs = []
	var jobs: Variant = d.get("available_jobs", [])
	if typeof(jobs) == TYPE_ARRAY:
		for j in jobs:
			if typeof(j) == TYPE_DICTIONARY:
				available_jobs.append(_sanitize_job(j))
	var aj: Variant = d.get("active_job", {})
	active_job = _sanitize_job(aj) if typeof(aj) == TYPE_DICTIONARY and not (aj as Dictionary).is_empty() else {}
	# Прокачка { truck_id: { up_id: level } } — уровни приводим к int (JSON хранит числа как float).
	var up: Variant = d.get("upgrades", {})
	upgrades = {}
	if typeof(up) == TYPE_DICTIONARY:
		for tid in up:
			var per := {}
			if typeof(up[tid]) == TYPE_DICTIONARY:
				for uid in up[tid]:
					per[uid] = int(up[tid][uid])
			upgrades[tid] = per
	_validate_vehicle_selection()

## Миграция старых сохранений: если id техники больше нет в VehicleDB, берём первый
## доступный новый транспорт и не трогаем остальной прогресс.
func _validate_vehicle_selection() -> void:
	if not VehicleDB.is_truck_available(selected_truck):
		selected_truck = VehicleDB.first_available_truck_id()
		selected_trailer = ""
		fuel = -1.0
	selected_trailer = VehicleDB.trailer_for_truck(selected_truck, selected_trailer)
	if cargo_target != "truck" and cargo_target != "trailer":
		cargo_target = "truck"
	if cargo_target == "trailer" and VehicleDB.get_trailer_bay(selected_trailer).is_empty():
		cargo_target = "truck"
		cargo_layout = []
	if cargo_contents.is_empty():
		cargo_target = "truck"
		cargo_layout = []

## Приводит заказ к нужным типам. Старое поле count означало физические элементы;
## новый формат хранит только тонны.
func _sanitize_job(j: Dictionary) -> Dictionary:
	var kind := str(j.get("kind", "coal"))
	var tons := float(j.get("tons", 0.0))
	if not j.has("tons") and j.has("count"):
		tons = Commodities.tons_for_items(kind, int(j.get("count", 0)))
	return {
		"id": int(j.get("id", 0)),
		"kind": kind,
		"tons": _clean_tons(tons),
		"from": _migrate_node_name(str(j.get("from", ""))),
		"to": _migrate_node_name(str(j.get("to", ""))),
		"reward": int(j.get("reward", 0)),
	}

func _sanitize_cargo_contents(contents: Dictionary, legacy_item_units := false) -> Dictionary:
	var clean := {}
	for commodity in contents:
		var id := str(commodity)
		if not Commodities.has(id):
			continue
		var tons := _stored_cargo_tons(id, contents[commodity], legacy_item_units)
		if tons > 0.0:
			clean[id] = tons
	return clean

func _sanitize_cargo_layout(layout: Array) -> Array[Dictionary]:
	var clean: Array[Dictionary] = []
	for value in layout:
		if typeof(value) != TYPE_DICTIONARY:
			continue
		var entry: Dictionary = value
		var kind := str(entry.get("kind", ""))
		if not Commodities.has(kind):
			continue
		var x := float(entry.get("x", 0.0))
		var y := float(entry.get("y", 0.0))
		var rotation := float(entry.get("rotation", 0.0))
		if not is_finite(x) or not is_finite(y) or not is_finite(rotation):
			continue
		clean.append({
			"kind": kind,
			"x": clampf(x, -2000.0, 2000.0),
			"y": clampf(y, -2000.0, 2000.0),
			"rotation": wrapf(rotation, -PI, PI),
		})
	return clean

func _stored_cargo_tons(commodity: String, value: Variant, legacy_item_units: bool) -> float:
	if legacy_item_units:
		return Commodities.tons_for_items(commodity, maxi(int(value), 0))
	return _clean_tons(maxf(float(value), 0.0))

func _clean_tons(tons: float) -> float:
	return snappedf(maxf(tons, 0.0), 0.001)

func _migrate_node_name(node_name: String) -> String:
	return str(LEGACY_NODE_RENAMES.get(node_name, node_name))

## Стирает сохранение и сбрасывает прогресс к началу из экрана настроек.
func reset_progress() -> void:
	route_name = ""
	route_length = 0.0
	route_hilly = false
	route_surface = "asphalt"
	route_progress_x = 0.0
	map_view_only = false
	route_from = ""
	load_commodity = "coal"
	load_cap = -1.0
	load_node = ""
	money = START_MONEY
	selected_truck = "dodge"
	selected_trailer = ""
	upgrades = {}
	fuel = -1.0
	current_node = "Город"
	garage_shown = false
	clear_cargo()
	node_stock = {}
	available_jobs = []
	active_job = {}
	if FileAccess.file_exists(SAVE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))
