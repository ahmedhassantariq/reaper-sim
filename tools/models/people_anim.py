"""Walk / idle / down actions for an MPFB game_engine rig (used by make_people.py).
Bone swing axes are found empirically (rotate, see where the child moves), so
the code doesn't depend on MakeHuman's bone roll conventions. In place (no
root motion): the game moves the figure. Walk: 1.1 s cycle, ~1.36 m/s."""
import bpy, math
from mathutils import Quaternion, Vector, Matrix

sc = bpy.context.window.scene
arm = [o for o in sc.objects if o.type == "ARMATURE"][0]
FPS = 30
sc.render.fps = FPS


def world_axis_local(pb, axis):
    """World-space axis expressed in the bone's local (rest) frame."""
    R = (arm.matrix_world.to_3x3() @ pb.bone.matrix_local.to_3x3()).normalized()
    return (R.inverted() @ Vector(axis)).normalized()


def reset():
    for pb in arm.pose.bones:
        pb.rotation_mode = "QUATERNION"
        pb.rotation_quaternion = Quaternion()
        pb.location = Vector()
    bpy.context.view_layer.update()


def tail_world(name):
    pb = arm.pose.bones[name]
    return arm.matrix_world @ pb.tail


def sign_for(bone, axis, probe_bone, want_dir):
    """+1 if rotating `bone` positively about world `axis` moves the probe
    bone's tail along `want_dir`, else -1."""
    reset()
    a = tail_world(probe_bone)
    pb = arm.pose.bones[bone]
    pb.rotation_quaternion = Quaternion(world_axis_local(pb, axis), math.radians(10))
    bpy.context.view_layer.update()
    b = tail_world(probe_bone)
    reset()
    return 1.0 if (b - a).dot(Vector(want_dir)) > 0 else -1.0


FWD = (0, -1, 0)       # MakeHuman faces -Y in Blender
X = (1, 0, 0)          # lateral axis: sagittal swings
Y = (0, 1, 0)          # forward axis: raising/lowering arms sideways
Z = (0, 0, 1)
S = {}
for side in ("l", "r"):
    S["thigh_" + side] = sign_for("thigh_" + side, X, "calf_" + side, FWD)
    S["calf_" + side] = -sign_for("calf_" + side, X, "foot_" + side, FWD)      # knee bends the foot BACK
    S["upperarm_" + side] = sign_for("upperarm_" + side, X, "lowerarm_" + side, FWD)
    S["lowerarm_" + side] = sign_for("lowerarm_" + side, X, "hand_" + side, FWD)
    # Lower the arm from the A-pose toward the body: hand should move to the centre line.
    reset()
    h = tail_world("hand_" + side)
    inward = Vector((-math.copysign(1.0, h.x), 0, 0))
    S["down_" + side] = sign_for("upperarm_" + side, Y, "hand_" + side, inward)


# The MakeHuman A-pose has the elbows already bent forward: measure that
# rest bend so "12 deg of elbow" means 12 deg from a straight arm.
REST_ELBOW = {}
for _side in ("l", "r"):
    _bu = arm.data.bones["upperarm_" + _side]
    _bl = arm.data.bones["lowerarm_" + _side]
    REST_ELBOW[_side] = math.degrees((_bu.tail_local - _bu.head_local).normalized().angle((_bl.tail_local - _bl.head_local).normalized()))


def rot(pb_name, axis, deg, sign=1.0):
    pb = arm.pose.bones[pb_name]
    return Quaternion(world_axis_local(pb, axis), math.radians(deg * sign))


def key_pose(frame, quats, pelvis_z=0.0):
    for pb in arm.pose.bones:
        pb.rotation_quaternion = quats.get(pb.name, Quaternion())
        pb.keyframe_insert("rotation_quaternion", frame=frame)
    pv = arm.pose.bones["pelvis"]
    pv.location = Vector((0, 0, 0))
    # pelvis location is in bone-local axes: move along world Z
    lz = world_axis_local(pv, Z) * pelvis_z
    pv.location = lz
    pv.keyframe_insert("location", frame=frame)


def arms_down(q, extra_l=0.0, extra_r=0.0):
    # A-pose -> arms hanging (~40 deg down), plus a forward/back swing.
    for side, sw in (("l", extra_l), ("r", extra_r)):
        q["upperarm_" + side] = rot("upperarm_" + side, Y, 40.0, S["down_" + side]) @ rot("upperarm_" + side, X, sw, S["upperarm_" + side])
        q["lowerarm_" + side] = rot("lowerarm_" + side, X, 12.0 + max(sw, 0.0) * 0.6 - REST_ELBOW[side], S["lowerarm_" + side])


def new_action(name):
    act = bpy.data.actions.get(name)
    if act:
        bpy.data.actions.remove(act)
    act = bpy.data.actions.new(name)
    arm.animation_data_create()
    arm.animation_data.action = act
    return act


actions = []
# --- walk: 1.1 s cycle (~1.35 m/s at a ~1.5 m stride pair), in place.
T = 1.1
N = int(round(T * FPS))
act = new_action("walk")
for f in range(N + 1):
    ph = 2 * math.pi * f / N
    q = {}
    for side, off in (("l", 0.0), ("r", math.pi)):
        p = ph + off
        q["thigh_" + side] = rot("thigh_" + side, X, 24.0 * math.sin(p), S["thigh_" + side])
        knee = 6.0 + 42.0 * max(0.0, math.cos(p)) ** 1.5
        q["calf_" + side] = rot("calf_" + side, X, knee, S["calf_" + side])
        q["foot_" + side] = rot("foot_" + side, X, -8.0 * math.sin(p), S["thigh_" + side])
    arms_down(q, extra_l=-16.0 * math.sin(ph), extra_r=-16.0 * math.sin(ph + math.pi))
    q["pelvis"] = rot("pelvis", Z, 4.0 * math.sin(ph))
    q["spine_02"] = rot("spine_02", Z, -6.0 * math.sin(ph))
    key_pose(f + 1, q, pelvis_z=0.025 * math.cos(2 * ph))
actions.append(act)

# --- idle: 4 s, breathing and a slow weight shift.
N = 4 * FPS
act = new_action("idle")
for f in range(0, N + 1, 5):
    ph = 2 * math.pi * f / N
    q = {}
    arms_down(q, 2.0 * math.sin(ph), 2.0 * math.sin(ph + 0.5))
    q["spine_03"] = rot("spine_03", X, 1.5 * math.sin(2 * ph))
    q["pelvis"] = rot("pelvis", Y, 2.0 * math.sin(ph))
    q["head"] = rot("head", Z, 6.0 * math.sin(ph * 0.5))
    key_pose(f + 1, q)
actions.append(act)

# --- down: lying on the ground (casualty / knocked over). Static pose; the
# game rotates the whole figure onto its back, this just relaxes the limbs.
act = new_action("down")
q = {}
arms_down(q, 0.0, 0.0)
for side in ("l", "r"):
    q["upperarm_" + side] = rot("upperarm_" + side, Y, 10.0, S["down_" + side])
    q["thigh_" + side] = rot("thigh_" + side, X, 8.0, S["thigh_" + side])
    q["calf_" + side] = rot("calf_" + side, X, 15.0, S["calf_" + side])
key_pose(1, q)
key_pose(10, q)
actions.append(act)

for a in actions:
    a.use_fake_user = True
arm.animation_data.action = bpy.data.actions["walk"]
sc.frame_start = 1
sc.frame_end = 34
print({"signs": S, "actions": [(a.name, [round(x) for x in a.frame_range]) for a in actions]})
