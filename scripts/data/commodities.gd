extends RefCounted
class_name Commodities
## Каталог перевозимых товаров товарной экономики. Каждый товар — насыпной/штучный груз,
## который грузится мини-игрой (load.gd), едет в кузове (cargo.gd) и отгружается на точке,
## которая его принимает (см. map.gd / game_state.gd). Сырьё (coal, iron_ore) добывается на
## точках-источниках без лимита; продукт (steel) производится на металлургическом заводе.
##   name  — подпись в UI;
##   color — цвет куска в кузове и на течке погрузки;
##   size  — габарит куска (мельче ящика → влезает больше);
##   mass  — масса одного куска (кусков много, каждый лёгкий).

const DATA := {
	"coal":     {"name": "Уголь",         "color": Color(0.14, 0.14, 0.16), "size": Vector2(16, 14), "mass": 0.25},
	"iron_ore": {"name": "Железная руда", "color": Color(0.46, 0.28, 0.22), "size": Vector2(16, 14), "mass": 0.30},
	"steel":    {"name": "Сталь",         "color": Color(0.55, 0.57, 0.62), "size": Vector2(18, 13), "mass": 0.40},
}

## Известен ли такой товар (id из DATA).
static func has(id: String) -> bool:
	return DATA.has(id)

static func name_of(id: String) -> String:
	return str(DATA.get(id, {}).get("name", id))

static func color_of(id: String) -> Color:
	return DATA.get(id, {}).get("color", Color(0.5, 0.5, 0.5))

static func size_of(id: String) -> Vector2:
	return DATA.get(id, {}).get("size", Vector2(16, 14))

static func mass_of(id: String) -> float:
	return float(DATA.get(id, {}).get("mass", 0.25))
