extends Node2D
class_name CloudSky
## Процедурное небо: несколько слоёв облаков с разным параллаксом, заполняемых СЛУЧАЙНО —
## чтобы небо отличалось между маршрутами (раньше облака были статичными узлами и повторялись).
## Текстуры — sprites/environment/sky/cloud_XX.png. Каждый слой — отдельный parallax_layer (своя скорость);
## облака добавляются в слой ДО входа в дерево, чтобы parallax_layer размножил их для бесшовности.

const PLX := preload("res://scripts/world/parallax_layer.gd")

const TEXTURES: Array[String] = [
	"res://sprites/environment/sky/cloud_01.png", "res://sprites/environment/sky/cloud_02.png", "res://sprites/environment/sky/cloud_03.png",
	"res://sprites/environment/sky/cloud_04.png", "res://sprites/environment/sky/cloud_05.png", "res://sprites/environment/sky/cloud_06.png",
]

## Слои от дальнего к ближнему. plx — параллакс (меньше = дальше/медленнее), tile — ширина
## тайла; count/scale/alpha/y — диапазоны [мин, макс] кол-ва облаков, масштаба, прозрачности, высоты.
const LAYERS := [
	{"plx": 0.03, "tile": 1500.0, "count": [2, 3], "scale": [0.30, 0.42], "alpha": [0.45, 0.60], "y": [-360.0, -300.0]},
	{"plx": 0.10, "tile": 1400.0, "count": [1, 2], "scale": [0.50, 0.66], "alpha": [0.82, 0.95], "y": [-320.0, -268.0]},
	{"plx": 0.20, "tile": 1600.0, "count": [2, 3], "scale": [0.74, 0.94], "alpha": [0.95, 1.00], "y": [-300.0, -240.0]},
]

## Оттенок облаков (rgb) и общий множитель прозрачности — для пасмурных сцен (серое небо load).
@export var tint: Color = Color(1, 1, 1, 1)
## Генерировать случайное небо в _ready. Сцены с маршрутом ставят false и зовут generate(seed)
## сами, чтобы небо зависело от маршрута (один маршрут → одно небо, разные → разные).
@export var auto_generate: bool = true

var _textures: Array = []

func _ready() -> void:
	for p in TEXTURES:
		_textures.append(load(p))
	if auto_generate:
		generate(randi())

## Перестроить небо по сидy: одинаковый сид даёт одинаковое небо, разные — разное.
func generate(seed_val: int) -> void:
	for c in get_children():
		c.queue_free()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	for cfg in LAYERS:
		var layer := Node2D.new()
		layer.set_script(PLX)
		layer.parallax = cfg["plx"]
		layer.tile_width = cfg["tile"]
		var n := rng.randi_range(cfg["count"][0], cfg["count"][1])
		var xs := _spread(rng, n, cfg["tile"])
		for i in n:
			layer.add_child(_make_cloud(rng, cfg, xs[i]))
		add_child(layer)  # вход в дерево → parallax_layer._ready размножит облака

func _make_cloud(rng: RandomNumberGenerator, cfg: Dictionary, x: float) -> Sprite2D:
	var s := Sprite2D.new()
	s.texture = _textures[rng.randi_range(0, _textures.size() - 1)]
	var sc := rng.randf_range(cfg["scale"][0], cfg["scale"][1])
	s.scale = Vector2(sc, sc)
	s.position = Vector2(x, rng.randf_range(cfg["y"][0], cfg["y"][1]))
	s.flip_h = rng.randf() < 0.5
	var a := rng.randf_range(cfg["alpha"][0], cfg["alpha"][1])
	s.self_modulate = Color(tint.r, tint.g, tint.b, tint.a * a)
	return s

## Раскидывает n позиций по ширине тайла (по ячейкам с джиттером), чтобы облака не слипались.
func _spread(rng: RandomNumberGenerator, n: int, tile: float) -> Array:
	var xs := []
	var cell := tile / float(maxi(n, 1))
	for i in n:
		xs.append(i * cell + rng.randf_range(0.12, 0.88) * cell)
	return xs
