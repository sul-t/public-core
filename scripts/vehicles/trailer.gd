extends RigidBody2D
class_name Trailer
## Прицеп: второе физическое тело (RigidBody2D) со своими колёсами на raycast-подвеске,
## сцепленное с тягачом через PinJoint2D в точке фаркопа. Сам не приводится — его тянет
## тягач, а шарнир позволяет складываться на переломах рельефа. Геометрия прицепа из
## VehicleDB.TRAILERS задана в координатах тягача (позади кабины, −X), поэтому при спавне
## ставим origin прицепа в origin тягача — кузов и колёса встают на штатные места.

@export var trailer_mass: float = 3.0
@export var suspension_rest_length: float = 40.0
## Повышенная частота делает пружины жёстче, демпфирование быстро гасит раскачку.
@export var suspension_frequency_hz: float = 5.2
@export var suspension_damping_ratio: float = 0.82
@export var suspension_max_travel: float = 16.0
@export var bump_stop_stiffness: float = 16000.0
## Сопротивление качению прицепа (чтобы не катился сам и гасил раскачку).
@export var rolling_resistance: float = 120.0
@export var debug_draw: bool = false
## Колёса задаются узлами сцены, чтобы визуал, подвеску и коллизии можно было
## настраивать вместе в редакторе без дублирования физической геометрии в коде.
@export var wheel_paths: Array[NodePath] = []

## id прицепа из VehicleDB.TRAILERS (выставить до добавления в дерево).
var trailer_id: String = ""
## Масса груза в прицепе (если есть кузов с грузом) — идёт в нагрузку подвески.
var extra_load: float = 0.0

var _wheels: Array[Wheel] = []

func _ready() -> void:
	mass = trailer_mass
	gravity_scale = 1.6
	continuous_cd = RigidBody2D.CCD_MODE_CAST_RAY
	can_sleep = false
	collision_layer = VehicleDB.LAYER_CHASSIS
	collision_mask = VehicleDB.LAYER_TERRAIN | VehicleDB.LAYER_CARGO
	center_of_mass_mode = RigidBody2D.CENTER_OF_MASS_MODE_CUSTOM
	# Низкий ЦТ в середине кузова — прицеп устойчивее и меньше виляет.
	center_of_mass = VehicleDB.trailer_center_of_mass(trailer_id)

	var visual_wheels: Array[Node2D] = []
	for wheel_path in wheel_paths:
		var wheel := get_node_or_null(wheel_path) as Node2D
		if wheel != null:
			visual_wheels.append(wheel)
	_build_wheels(visual_wheels)

func _build_wheels(visual_wheels: Array[Node2D]) -> void:
	for vw in visual_wheels:
		# Высота покоя и крайние положения задаются отдельно для каждой оси в
		# редактора и передаются через VehicleDB.
		var default_attach_y := vw.position.y - (suspension_rest_length - VehicleDB.WHEEL_R)
		var attach_y := float(vw.get_meta("suspension_upper_y", default_attach_y))
		var lower_y := float(vw.get_meta(
				"suspension_lower_y", vw.position.y + suspension_max_travel))
		var wheel_rest_length := vw.position.y - attach_y + VehicleDB.WHEEL_R
		var ray_length := maxf(
				lower_y - attach_y + VehicleDB.WHEEL_R, wheel_rest_length)
		var ray := RayCast2D.new()
		ray.position = Vector2(vw.position.x, attach_y)
		ray.target_position = Vector2(0.0, ray_length)
		ray.collision_mask = VehicleDB.LAYER_TERRAIN
		ray.enabled = true
		add_child(ray)
		_wheels.append(Wheel.new(ray, vw, wheel_rest_length, VehicleDB.WHEEL_R,
				ray_length, attach_y, false, bump_stop_stiffness))

## Выравнивает прицеп по дороге до создания PinJoint2D, чтобы сцепка не падала и не
## натягивала шарнир в первый физический кадр.
func place_on_surface(center_x: float, angle: float, surface_at: Callable) -> void:
	if _wheels.is_empty() or not surface_at.is_valid():
		global_position.x = center_x
		return
	global_rotation = angle
	global_position.x = center_x
	var gravity := float(ProjectSettings.get_setting("physics/2d/default_gravity", 980.0))
	var omega := TAU * maxf(suspension_frequency_hz, 0.001)
	var compression := gravity * gravity_scale / (omega * omega)
	var root_y := 0.0
	for wheel in _wheels:
		var local_contact := Vector2(
			wheel.ray.position.x,
			wheel.attach_y + wheel.rest_length - compression
		)
		var rotated_contact := local_contact.rotated(global_rotation)
		var contact_x := center_x + rotated_contact.x
		root_y += float(surface_at.call(contact_x)) - rotated_contact.y
	global_position.y = root_y / float(_wheels.size())

func _integrate_forces(state: PhysicsDirectBodyState2D) -> void:
	if _wheels.is_empty():
		return
	var load_per_wheel := (trailer_mass + extra_load) / float(_wheels.size())
	Wheel.apply_suspension(state, _wheels, load_per_wheel, suspension_frequency_hz,
			suspension_damping_ratio)

	var forward := state.transform.x.normalized()
	var origin := state.transform.origin
	var speed := state.linear_velocity.dot(forward)
	var dt := state.step
	for w in _wheels:
		w.visual.position.y = w.visual_y()
		w.visual.rotation += speed * dt / VehicleDB.WHEEL_R
		if w.grounded and absf(speed) > 5.0:
			var tangent := Vector2(-w.normal.y, w.normal.x)
			if tangent.dot(forward) < 0.0:
				tangent = -tangent
			state.apply_force(-tangent * signf(speed) * rolling_resistance, w.contact - origin)
	if debug_draw:
		queue_redraw()

func _draw() -> void:
	for w in _wheels:
		var a := Vector2(w.ray.position)
		draw_line(a, a + Vector2(0, w.current_length), Color.LIME if w.grounded else Color.GRAY, 2.0)
