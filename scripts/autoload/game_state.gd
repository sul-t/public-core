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
## в кусках (-1 = без лимита, как сырьевые источники; у продукта = склад точки); load_node —
## точка-источник (с её склада списываем продукт при возврате, см. load.gd).
var load_commodity: String = "coal"
var load_cap: int = -1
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

## Загруженный на источнике груз. cargo_kind == "" — обычный авто-груз (ящики по capacity);
## "coal" — уголь, загруженный на локации «Уголь» (см. load.gd). cargo_count — сколько кусков
## загружено. Доставка платит за доставленные куски и сбрасывает груз (см. drive.gd).
var cargo_kind: String = ""
var cargo_count: int = 0
## Где лежит насыпной груз текущего рейса: "truck" или "trailer".
var cargo_target: String = "truck"

## Сбрасывает загруженный груз (после доставки / смены техники).
func clear_cargo() -> void:
	cargo_kind = ""
	cargo_count = 0
	cargo_target = "truck"

# ── Склады точек и переработка ─────────────────────────────────────────────────
## Запас товаров на точках: { имя_точки: { commodity: количество } }. Металлургический завод
## копит доставленное сырьё и варит из него продукт; продукт лежит на складе той же точки и
## грузится оттуда (см. map.gd / load.gd). Сохраняется (долговременный прогресс).
var node_stock: Dictionary = {}

## Сколько товара на складе точки (0, если записи нет).
func node_stock_of(node: String, commodity: String) -> int:
	return int((node_stock.get(node, {}) as Dictionary).get(commodity, 0))

## Меняет запас товара на складе точки на delta (не опускается ниже 0).
func _add_node_stock(node: String, commodity: String, delta: int) -> void:
	if not node_stock.has(node):
		node_stock[node] = {}
	var cur := int((node_stock[node] as Dictionary).get(commodity, 0))
	node_stock[node][commodity] = maxi(cur + delta, 0)

## Переработка: пока на складе хватает на партию (все inputs рецепта), списывает входы и
## добавляет один output. Накопительно — продукт копится, пока есть сырьё.
func process_node_recipe(node: String, recipe: Dictionary) -> void:
	if recipe.is_empty():
		return
	var inputs: Dictionary = recipe.get("inputs", {})
	var output: String = str(recipe.get("output", ""))
	if output == "" or inputs.is_empty():
		return
	while _recipe_ready(node, inputs):
		for ing in inputs:
			_add_node_stock(node, str(ing), -int(inputs[ing]))
		_add_node_stock(node, output, 1)

func _recipe_ready(node: String, inputs: Dictionary) -> bool:
	for ing in inputs:
		if node_stock_of(node, str(ing)) < int(inputs[ing]):
			return false
	return true

## Отгрузка везомого товара на точке: оплата count·price; сырьё, нужное рецепту точки, ложится
## на её склад и запускает переработку; иначе товар просто продаётся (финальный покупатель).
## Заодно закрывает совпавший активный заказ. Сбрасывает груз и сохраняется. Возвращает выручку.
func deliver_to_node(node: String, commodity: String, count: int, price: int, recipe := {}) -> int:
	if count <= 0:
		return 0
	var revenue := count * price
	money += float(revenue)
	# Сырьё для переработки — на склад точки; затем варим продукт.
	if not recipe.is_empty() and (recipe.get("inputs", {}) as Dictionary).has(commodity):
		_add_node_stock(node, commodity, count)
		process_node_recipe(node, recipe)
	# Закрытие активного заказа (если довезли нужное в нужную точку в нужном объёме).
	if has_active_job() and str(active_job.get("kind", "")) == commodity \
			and str(active_job.get("to", "")) == node and count >= int(active_job.get("count", 0)):
		money += float(int(active_job.get("reward", 0)))
		complete_active_job()
	clear_cargo()
	save_game()
	return revenue

# ── Заказы на доставку (контракты) ─────────────────────────────────────────────
## Доступные на карте заказы и принятый сейчас (один за раз; {} = нет). Заказ:
## {id:int, kind:"coal", count:int, from:String, to:String, reward:int}. Генерирует карта
## (map.gd, ей известен граф), оплата — на точке назначения (drive.gd._arrive). Сохраняются.
var available_jobs: Array = []
var active_job: Dictionary = {}

func has_active_job() -> bool:
	return not active_job.is_empty()

## Принять заказ: делаем его активным и убираем из доступных.
func accept_job(job: Dictionary) -> void:
	active_job = job.duplicate(true)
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
## Стартовый баланс игрока (₽).
const START_MONEY := 1500.0
## Цена топлива на заправке (₽ за единицу).
const FUEL_PRICE := 20.0
## Базовая ставка за один ДОСТАВЛЕННЫЙ ящик. Множится на длину рейса (в «км» = px/1000)
## и на сложность покрытия (Surface.pay_factor) — дальние и трудные рейсы выгоднее.
const PAY_PER_CRATE := 9.0
## Ставка за один доставленный кусок угля (кусков много и они мельче ящика — дешевле).
const PAY_PER_COAL := 4.0

## Деньги игрока (₽). Тратятся на топливо, начисляются за доставленный груз.
## Потеря груза НЕ штрафуется — за потерянный ящик просто не платят (см. delivery_pay).
var money: float = START_MONEY

## Оплата за доставку: ставка за ящик × число доставленных × длина(км) × сложность покрытия.
## Возвращает 0, если ничего не довезли (без штрафа за потерю).
func delivery_pay(delivered: int, length_px: float, surface: String, hilly: bool, rate := PAY_PER_CRATE) -> int:
	if delivered <= 0:
		return 0
	var dist_km := maxf(length_px / 1000.0, 1.0)
	var diff := Surface.pay_factor(Surface.base_of(surface))
	if hilly:
		diff += 0.3
	return int(round(rate * float(delivered) * dist_km * diff))

## Стоимость заправки на `units` единиц топлива (₽).
func fuel_cost(units: float) -> float:
	return units * FUEL_PRICE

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
## уровень L→L+1 стоит base_cost·(L+1). Со старта (START_MONEY) хватает на пару ранних
## уровней, полный фарш — цель на накопление.
const UPGRADES := {
	"engine": {"name": "Двигатель", "stat": "acceleration", "per_level": 0.09, "max_level": 5, "base_cost": 200, "hint": "тяга / разгон"},
	"speed": {"name": "Трансмиссия", "stat": "max_speed", "per_level": 0.06, "max_level": 5, "base_cost": 180, "hint": "максималка"},
	"tank": {"name": "Бак", "stat": "fuel_capacity", "per_level": 0.15, "max_level": 5, "base_cost": 140, "hint": "запас хода"},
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
const LEGACY_NODE_RENAMES := {"Печь": "Металлургический завод"}

## Загружаем прогресс при старте игры (autoload готов до первой сцены).
func _ready() -> void:
	load_game()

## Сохраняет долговременный прогресс: деньги, выбранная техника, прокачка, топливо,
## позиция на карте и загруженный груз. Маршрут НЕ сохраняем — он временный (задаётся при
## выборе на карте). Пишет JSON в SAVE_PATH.
func save_game() -> void:
	var data := {
		"money": money,
		"selected_truck": selected_truck,
		"selected_trailer": selected_trailer,
		"upgrades": upgrades,
		"fuel": fuel,
		"current_node": current_node,
		"garage_shown": garage_shown,
		"cargo_kind": cargo_kind,
		"cargo_count": cargo_count,
		"cargo_target": cargo_target,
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
	money = float(d.get("money", money))
	selected_truck = str(d.get("selected_truck", selected_truck))
	selected_trailer = str(d.get("selected_trailer", selected_trailer))
	fuel = float(d.get("fuel", fuel))
	current_node = _migrate_node_name(str(d.get("current_node", current_node)))
	garage_shown = bool(d.get("garage_shown", garage_shown))
	cargo_kind = str(d.get("cargo_kind", cargo_kind))
	cargo_count = int(d.get("cargo_count", cargo_count))
	cargo_target = str(d.get("cargo_target", cargo_target))
	# Склады точек { точка: { товар: количество } } — количества к int (JSON хранит числа как float).
	node_stock = {}
	var ns: Variant = d.get("node_stock", {})
	if typeof(ns) == TYPE_DICTIONARY:
		for nd in ns:
			var node_name := _migrate_node_name(str(nd))
			var per: Dictionary = node_stock.get(node_name, {})
			if typeof(ns[nd]) == TYPE_DICTIONARY:
				for com in ns[nd]:
					per[com] = int(per.get(com, 0)) + int(ns[nd][com])
			node_stock[node_name] = per
	# Заказы: числовые поля приводим к int (JSON хранит числа как float).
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

## Приводит заказ из JSON к нужным типам (id/count/reward — int, остальное — строки).
func _sanitize_job(j: Dictionary) -> Dictionary:
	return {
		"id": int(j.get("id", 0)),
		"kind": str(j.get("kind", "coal")),
		"count": int(j.get("count", 0)),
		"from": _migrate_node_name(str(j.get("from", ""))),
		"to": _migrate_node_name(str(j.get("to", ""))),
		"reward": int(j.get("reward", 0)),
	}

func _migrate_node_name(node_name: String) -> String:
	return str(LEGACY_NODE_RENAMES.get(node_name, node_name))

## Стирает сохранение и сбрасывает прогресс к началу (для будущей кнопки «Новая игра»).
func reset_progress() -> void:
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
