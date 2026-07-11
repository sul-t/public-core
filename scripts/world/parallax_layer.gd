extends Node2D
## Бесконечный горизонтальный слой фона с параллаксом.
## Художество рисуется для ОДНОГО тайла (локальный x: 0..tile_width).
## В _ready тайл копируется в обе стороны; в _process слой едет за камерой
## и зацикливается, создавая бесконечный фон.

## 1.0 — движется как мир (передний план); меньше — медленнее (даль); 0 — статичен.
@export var parallax: float = 1.0
## Период повторения содержимого по X, пиксели.
@export var tile_width: float = 512.0
## Сколько копий тайла добавить в каждую сторону (для покрытия экрана).
@export var copies_each_side: int = 2

var _cam: Camera2D

func _ready() -> void:
	_cam = get_viewport().get_camera_2d()
	# Размножаем исходный тайл влево и вправо.
	var originals := get_children()
	for i in range(-copies_each_side, copies_each_side + 1):
		if i == 0:
			continue
		for child in originals:
			var dup := child.duplicate() as Node2D
			dup.position.x += i * tile_width
			add_child(dup)

func _process(_delta: float) -> void:
	if _cam == null:
		_cam = get_viewport().get_camera_2d()
		if _cam == null:
			return
	# Сдвигаем слой за камерой с учётом параллакса и заворачиваем по tile_width.
	var camx := _cam.global_position.x
	var d := -parallax * camx
	global_position.x = camx + d - tile_width * roundf(d / tile_width)
