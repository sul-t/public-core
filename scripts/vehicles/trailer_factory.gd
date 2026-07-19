extends RefCounted
class_name TrailerFactory
## Создаёт физический прицеп и сцепляет его с грузовиком единым способом во всех сценах.

const TRAILER_SCENES := {
	"dodge_utility": preload("res://scenes/vehicles/dodge_utility_trailer.tscn"),
}

static func attach(
		parent: Node,
		truck: RigidBody2D,
		truck_id: String,
		trailer_id: String,
		surface_at := Callable()
) -> Trailer:
	var resolved_id := VehicleDB.trailer_for_truck(truck_id, trailer_id)
	if resolved_id.is_empty():
		return null
	var trailer_scene := TRAILER_SCENES.get(resolved_id) as PackedScene
	if trailer_scene == null:
		push_error("Для прицепа '%s' не назначена игровая сцена" % resolved_id)
		return null

	var trailer := trailer_scene.instantiate() as Trailer
	if trailer == null:
		push_error("Корень сцены прицепа '%s' должен использовать trailer.gd" % resolved_id)
		return null
	trailer.name = "Trailer"
	trailer.trailer_id = resolved_id
	parent.add_child(trailer)
	trailer.global_position = truck.global_position
	trailer.global_rotation = truck.global_rotation
	if surface_at.is_valid():
		trailer.place_on_surface(truck.global_position.x, truck.global_rotation, surface_at)
	parent.move_child(trailer, truck.get_index())

	var joint := PinJoint2D.new()
	joint.name = "Hitch"
	parent.add_child(joint)
	joint.global_position = truck.to_global(VehicleDB.hitch_for_truck(truck_id))
	joint.node_a = truck.get_path()
	joint.node_b = trailer.get_path()
	return trailer
