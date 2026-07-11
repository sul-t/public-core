extends RefCounted
class_name TrailerFactory
## Создаёт физический прицеп и сцепляет его с грузовиком единым способом во всех сценах.

static func attach(parent: Node, truck: RigidBody2D, truck_id: String, trailer_id: String) -> Trailer:
	var resolved_id := VehicleDB.trailer_for_truck(truck_id, trailer_id)
	if resolved_id.is_empty():
		return null

	var trailer := Trailer.new()
	trailer.name = "Trailer"
	trailer.trailer_id = resolved_id
	parent.add_child(trailer)
	trailer.global_position = truck.global_position
	parent.move_child(trailer, truck.get_index())

	var joint := PinJoint2D.new()
	joint.name = "Hitch"
	parent.add_child(joint)
	joint.global_position = truck.to_global(VehicleDB.hitch_for_truck(truck_id))
	joint.node_a = truck.get_path()
	joint.node_b = trailer.get_path()
	return trailer
