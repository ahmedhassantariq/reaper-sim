class_name PeoplePoses
extends RefCounted
## Poses authored in Godot on the people's skeletons (the glTF models from
## make_people.py stay untouched), for bake_people_vat.gd:
##   dig  kneeling on the right knee, left foot planted ahead, bent over,
##        both arms working at the ground in front: a 1.6 s cycle (someone
##        digging in a roadside IED; mission 3).
## Bone swing directions are found by trying them (rotate, see where the
## child bone moves), like tools/models/people_anim.py does in Blender, so
## nothing depends on MakeHuman's bone roll conventions. Models face +Z,
## Y up, left = +X (Blender -Y via glTF). Angles are by eye, not motion data.

const DIG_S := 1.6                 ## one dig stroke
const DIG_DROP := 0.42             ## pelvis lowered (the bake then sets the lowest vertex on the ground)
const FWD := Vector3(0, 0, 1)
const LAT := Vector3(1, 0, 0)      ## sagittal swings turn about the lateral axis
const AXF := Vector3(0, 0, 1)      ## arm raise/lower turns about the forward axis


static func _idx(sk: Skeleton3D, bone: String) -> int:
	var i := sk.find_bone(bone)
	assert(i >= 0, "bone " + bone)
	return i


## Rotation of `bone` by `deg` about world `axis`, as a delta in the bone's
## own rest frame (so children follow, and a child's angle is relative to
## its parent's, as in Blender's pose mode).
static func rot(sk: Skeleton3D, bone: String, axis: Vector3, deg: float) -> Quaternion:
	var b := sk.get_bone_global_rest(_idx(sk, bone)).basis.orthonormalized()
	return Quaternion((b.inverse() * axis).normalized(), deg_to_rad(deg))


## Pose the skeleton: q = bone -> delta rotation, pelvis lowered by `drop` m.
static func apply(sk: Skeleton3D, q: Dictionary, drop: float = 0.0) -> void:
	sk.reset_bone_poses()
	for bone: String in q:
		var i := _idx(sk, bone)
		sk.set_bone_pose_rotation(i, sk.get_bone_rest(i).basis.get_rotation_quaternion() * (q[bone] as Quaternion))
	if drop != 0.0:
		var pv := _idx(sk, "pelvis")
		var parent_b := sk.get_bone_global_rest(sk.get_bone_parent(pv)).basis.orthonormalized()
		sk.set_bone_pose_position(pv, sk.get_bone_rest(pv).origin + parent_b.inverse() * Vector3(0, -drop, 0))
	sk.force_update_all_bone_transforms()


static func _origin(sk: Skeleton3D, bone: String) -> Vector3:
	return sk.get_bone_global_pose(_idx(sk, bone)).origin


## +1 if turning `bone` positively about `axis` moves `probe` along `want`.
static func _sign(sk: Skeleton3D, bone: String, axis: Vector3, probe: String, want: Vector3) -> float:
	apply(sk, {})
	var a := _origin(sk, probe)
	apply(sk, {bone: rot(sk, bone, axis, 10.0)})
	var b := _origin(sk, probe)
	apply(sk, {})
	return 1.0 if (b - a).dot(want) > 0.0 else -1.0


static func signs(sk: Skeleton3D) -> Dictionary:
	var s := {}
	for side: String in ["l", "r"]:
		s["thigh_" + side] = _sign(sk, "thigh_" + side, LAT, "foot_" + side, FWD)          # leg swings forward
		s["calf_" + side] = -_sign(sk, "calf_" + side, LAT, "foot_" + side, FWD)           # knee bends the foot BACK
		s["foot_" + side] = _sign(sk, "foot_" + side, LAT, "ball_" + side, Vector3.UP)     # toes up
		s["upperarm_" + side] = _sign(sk, "upperarm_" + side, LAT, "hand_" + side, FWD)    # arm swings forward
		s["lowerarm_" + side] = _sign(sk, "lowerarm_" + side, LAT, "middle_01_" + side, FWD)
		var hx := _origin(sk, "hand_" + side).x
		s["down_" + side] = _sign(sk, "upperarm_" + side, AXF, "hand_" + side, Vector3(-signf(hx), 0, 0))  # A-pose -> hanging
	for b: String in ["spine_01", "spine_02", "spine_03", "neck_01"]:
		s[b] = _sign(sk, b, LAT, "head", FWD)                                                # bends forward
	s["head"] = s["neck_01"]           # no child bone to probe; same roll as the neck
	return s


## The dig pose at time t (s) in the cycle.
static func dig(sk: Skeleton3D, s: Dictionary, t: float) -> Dictionary:
	var ph := TAU * t / DIG_S
	var q := {}
	# Left (front) leg: thigh level, shin vertical, foot flat.
	q["thigh_l"] = rot(sk, "thigh_l", LAT, 85.0 * s.thigh_l)
	q["calf_l"] = rot(sk, "calf_l", LAT, 88.0 * s.calf_l)
	# Right leg: thigh straight down, knee on the ground, shin back along it,
	# toes tucked under.
	q["thigh_r"] = rot(sk, "thigh_r", LAT, 6.0 * s.thigh_r)
	q["calf_r"] = rot(sk, "calf_r", LAT, 96.0 * s.calf_r)
	q["foot_r"] = rot(sk, "foot_r", LAT, -60.0 * s.foot_r)
	# Bent over the hole, bobbing with each stroke.
	var bob := 5.0 * sin(ph)
	q["spine_01"] = rot(sk, "spine_01", LAT, (26.0 + bob * 0.4) * s.spine_01)
	q["spine_02"] = rot(sk, "spine_02", LAT, (20.0 + bob) * s.spine_02)
	q["spine_03"] = rot(sk, "spine_03", LAT, 12.0 * s.spine_03)
	q["head"] = rot(sk, "head", LAT, 12.0 * s.head)
	# Both arms down to the ground ahead and back: hands together, as with a
	# short shovel or hands scooping.
	for side: String in ["l", "r"]:
		var swing := 24.0 + 14.0 * sin(ph)
		var elbow := 14.0 + 12.0 * cos(ph)
		# Lower from the A-pose to hanging first, then swing forward (the
		# other order swings the A-pose arm out sideways).
		q["upperarm_" + side] = rot(sk, "upperarm_" + side, LAT, swing * s["upperarm_" + side]) \
			* rot(sk, "upperarm_" + side, AXF, 42.0 * s["down_" + side])
		q["lowerarm_" + side] = rot(sk, "lowerarm_" + side, LAT, elbow * s["lowerarm_" + side])
	return q
