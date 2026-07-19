extends RefCounted
class_name Commodities
## Каталог перевозимых товаров товарной экономики. Каждый товар — насыпной/штучный груз,
## который грузится мини-игрой (load.gd), едет в кузове (cargo.gd) и отгружается на точке,
## которая его принимает (см. map.gd / game_state.gd). Сырьё (coal, iron_ore) добывается на
## точках-источниках без лимита; продукт (steel) производится на металлургическом заводе.
##   name  — подпись в UI;
##   color — цвет куска в кузове и на течке погрузки;
##   size  — габарит куска (мельче ящика → влезает больше);
##   mass  — масса одного физического элемента в тоннах. Экономика, склады и UI работают
##           только с тоннами; элементы нужны лишь для физики и визуального заполнения кузова.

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

## Число физических элементов, соответствующее массе. Груз всегда создаётся такими
## элементами, поэтому штатные значения кратны mass_of(id); round убирает погрешность float.
static func items_for_tons(id: String, tons: float) -> int:
	if not has(id) or tons <= 0.0:
		return 0
	return maxi(int(round(tons / mass_of(id))), 0)

static func tons_for_items(id: String, item_count: int) -> float:
	if not has(id) or item_count <= 0:
		return 0.0
	return snappedf(float(item_count) * mass_of(id), 0.001)

## Компактное единообразное отображение: 2 т, 1.8 т или 0.25 т без потери полезной точности.
static func format_tons(tons: float) -> String:
	var value := snappedf(maxf(tons, 0.0), 0.01)
	if is_equal_approx(value, round(value)):
		return "%d т" % int(round(value))
	if is_equal_approx(value * 10.0, round(value * 10.0)):
		return "%.1f т" % value
	return "%.2f т" % value
