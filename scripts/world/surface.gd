extends RefCounted
class_name Surface
## Типы дорожного покрытия и их влияние на ход. Колесо читает покрытие под собой
## (см. truck.gd / trailer.gd) и домножает на эти коэффициенты:
##   grip     — множитель тяги (низкий = проскальзывание, машина буксует);
##   rolling  — множитель сопротивления качению (высокий = вязнет, теряет ход).
## Асфальт — база (1.0 / 1.0).

enum Type { ASPHALT, MUD, ICE, SAND, SNOW }

## grip / rolling / pay / цвет полосы покрытия (для отрисовки поверхности).
## SNOW — среднее сцепление и сопротивление; цвет холодный белёсо-серый, заметно
## отличается от голубоватого льда и тёмного асфальта.
##   pay — множитель оплаты за доставку (сложная дорога → дороже рейс, см. GameState).
const DATA := {
	Type.ASPHALT: {"grip": 1.0, "rolling": 1.0, "pay": 1.0, "color": Color(0.26, 0.27, 0.29)},
	Type.MUD:     {"grip": 0.7, "rolling": 2.5, "pay": 1.5, "color": Color(0.40, 0.30, 0.18)},
	Type.ICE:     {"grip": 0.20, "rolling": 0.6, "pay": 1.6, "color": Color(0.72, 0.85, 0.92)},
	Type.SAND:    {"grip": 0.65, "rolling": 3.0, "pay": 1.4, "color": Color(0.84, 0.74, 0.42)},
	Type.SNOW:    {"grip": 0.85, "rolling": 1.4, "pay": 1.3, "color": Color(0.90, 0.92, 0.96)},
}

static func grip(t: int) -> float:
	return DATA[t]["grip"]

static func rolling(t: int) -> float:
	return DATA[t]["rolling"]

## Множитель оплаты за доставку по покрытию (сложнее дорога — дороже рейс).
static func pay_factor(t: int) -> float:
	return DATA[t]["pay"]

static func color(t: int) -> Color:
	return DATA[t]["color"]

## Базовое покрытие маршрута по строке из map.gd EDGES / GameState.route_surface.
## Неизвестное / отсутствующее значение → асфальт.
static func base_of(route_surface: String) -> int:
	match route_surface:
		"mud": return Type.MUD
		"snow": return Type.SNOW
		"sand": return Type.SAND
		"ice": return Type.ICE
		_: return Type.ASPHALT

static func name_of(t: int) -> String:
	match t:
		Type.MUD: return "Грязь"
		Type.ICE: return "Лёд"
		Type.SAND: return "Песок"
		Type.SNOW: return "Снег"
		_: return "Асфальт"
