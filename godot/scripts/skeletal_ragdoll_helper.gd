extends RefCounted
class_name SkeletalRagdollHelper
## Membangun & mengendalikan true multi-bone skeletal ragdoll (Godot 4.3+ PhysicalBoneSimulator3D)
## untuk Skeleton3D pada Rusdi (infantry_beret.glb) & Prabowo (businessman.glb).

# Definisi bone: [bone_name, child_tip_bone (kosong = pakai panjang default), radius, fallback_len, mass, swing_deg, twist_deg]
const RUSDI_BONES := [
	["Hips", "Spine", 0.17, 0.22, 16.0, 0.0, 0.0],
	["Spine", "Chest", 0.16, 0.22, 12.0, 28.0, 20.0],
	["Chest", "Neck", 0.18, 0.24, 14.0, 32.0, 22.0],
	["Head", "", 0.15, 0.24, 5.5, 42.0, 35.0],
	["UpperArm.L", "Forearm.L", 0.08, 0.28, 3.2, 75.0, 40.0],
	["Forearm.L", "Hand.L", 0.065, 0.26, 2.2, 65.0, 25.0],
	["UpperArm.R", "Forearm.R", 0.08, 0.28, 3.2, 75.0, 40.0],
	["Forearm.R", "Hand.R", 0.065, 0.26, 2.2, 65.0, 25.0],
	["Thigh.L", "Shin.L", 0.10, 0.40, 6.5, 65.0, 25.0],
	["Shin.L", "Foot.L", 0.08, 0.38, 4.5, 55.0, 15.0],
	["Thigh.R", "Shin.R", 0.10, 0.40, 6.5, 65.0, 25.0],
	["Shin.R", "Foot.R", 0.08, 0.38, 4.5, 55.0, 15.0],
]

const BUSINESSMAN_BONES := [
	["Body", "Hips", 0.20, 0.22, 18.0, 0.0, 0.0],
	["Hips", "Torso", 0.19, 0.24, 14.0, 26.0, 18.0],
	["Chest", "Neck", 0.21, 0.26, 16.0, 30.0, 20.0],
	["Head", "", 0.17, 0.26, 6.0, 40.0, 32.0],
	["UpperArm.L", "LowerArm.L", 0.09, 0.30, 3.5, 75.0, 40.0],
	["LowerArm.L", "Wrist.L", 0.075, 0.28, 2.4, 65.0, 25.0],
	["UpperArm.R", "LowerArm.R", 0.09, 0.30, 3.5, 75.0, 40.0],
	["LowerArm.R", "Wrist.R", 0.075, 0.28, 2.4, 65.0, 25.0],
	["UpperLeg.L", "LowerLeg.L", 0.11, 0.42, 7.0, 65.0, 25.0],
	["LowerLeg.L", "", 0.09, 0.40, 5.0, 55.0, 15.0],
	["UpperLeg.R", "LowerLeg.R", 0.11, 0.42, 7.0, 65.0, 25.0],
	["LowerLeg.R", "", 0.09, 0.40, 5.0, 55.0, 15.0],
]


static func build_simulator(skel: Skeleton3D) -> PhysicalBoneSimulator3D:
	if skel == null:
		return null
	var existing := skel.get_node_or_null("RagdollSimulator") as PhysicalBoneSimulator3D
	if existing != null:
		return existing

	var specs: Array = RUSDI_BONES if skel.find_bone("Thigh.L") >= 0 else BUSINESSMAN_BONES
	var sim := PhysicalBoneSimulator3D.new()
	sim.name = "RagdollSimulator"
	sim.active = false
	skel.add_child(sim)

	var pmat := PhysicsMaterial.new()
	pmat.friction = 0.72
	pmat.bounce = 0.05

	var created := 0
	for s in specs:
		var bname: String = s[0]
		var tip_name: String = s[1]
		var radius: float = float(s[2])
		var fallback_len: float = float(s[3])
		var mass_val: float = float(s[4])
		var swing_deg: float = float(s[5])
		var twist_deg: float = float(s[6])

		var bidx := skel.find_bone(bname)
		if bidx < 0:
			continue

		var rest := skel.get_bone_global_rest(bidx)
		var bone_dir := Vector3.UP
		var bone_len := fallback_len
		if not tip_name.is_empty():
			var tidx := skel.find_bone(tip_name)
			if tidx >= 0:
				var tip_rest := skel.get_bone_global_rest(tidx)
				var delta_world := tip_rest.origin - rest.origin
				if delta_world.length() > 0.04:
					bone_len = delta_world.length()
					# Konversi arah ke ruang lokal bone
					bone_dir = (rest.basis.inverse() * delta_world).normalized()
		elif bname.begins_with("LowerLeg") or bname.begins_with("Shin"):
			bone_dir = Vector3.DOWN

		var pb := PhysicalBone3D.new()
		pb.name = "PB_" + bname.replace(".", "_")
		pb.bone_name = bname
		pb.mass = mass_val
		pb.friction = 0.72
		pb.bounce = 0.05
		pb.linear_damp = 0.25
		pb.angular_damp = 0.35
		pb.can_sleep = true
		pb.collision_layer = 0 # tidak saling menabrak antar-bone sendiri
		pb.collision_mask = 1  # menabrak lantai, tembok, kusen, meja

		# Orientasikan kapsul (sumbu Y) sepanjang bone_dir di ruang lokal bone
		var cap_basis := _basis_from_y(bone_dir)
		var body_off := Transform3D(cap_basis, bone_dir * (bone_len * 0.5))
		pb.body_offset = body_off
		pb.joint_offset = body_off.affine_inverse()

		if created == 0:
			pb.joint_type = PhysicalBone3D.JOINT_TYPE_NONE
		else:
			pb.joint_type = PhysicalBone3D.JOINT_TYPE_CONE
			pb.set("joint_constraints/swing_span", swing_deg)
			pb.set("joint_constraints/twist_span", twist_deg)
			pb.set("joint_constraints/bias", 0.3)
			pb.set("joint_constraints/softness", 0.8)
			pb.set("joint_constraints/relaxation", 1.0)

		var cs := CollisionShape3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = minf(radius, bone_len * 0.48)
		cap.height = maxf(bone_len, cap.radius * 2.1)
		cs.shape = cap
		pb.add_child(cs)

		sim.add_child(pb)
		created += 1

	if created == 0:
		sim.queue_free()
		return null
	return sim


static func start_ragdoll(sim: PhysicalBoneSimulator3D, shot_dir: Vector3, strength: float, lift: float, headshot: bool) -> void:
	if sim == null or not is_instance_valid(sim):
		return
	sim.active = true
	sim.physical_bones_start_simulation()

	var flat := Vector3(shot_dir.x, 0.0, shot_dir.z)
	if flat.length_squared() < 0.01:
		flat = Vector3.BACK
	flat = flat.normalized()
	var main_imp := flat * strength + Vector3.UP * lift

	# Terapkan impuls realistis: lebih keras pada kepala saat headshot atau dada/pinggul saat body/kick
	for ch in sim.get_children():
		if ch is PhysicalBone3D:
			var pb := ch as PhysicalBone3D
			var bn: String = String(pb.bone_name)
			var mult := 0.55
			if headshot and bn == "Head":
				mult = 2.1
			elif bn in ["Chest", "Hips", "Body", "Spine"]:
				mult = 1.15 if not headshot else 0.75
			elif bn.contains("Arm"):
				mult = 0.7
			pb.apply_central_impulse(main_imp * pb.mass * mult)


static func stop_ragdoll(sim: PhysicalBoneSimulator3D) -> Vector3:
	if sim == null or not is_instance_valid(sim):
		return Vector3.INF
	var root_pos := Vector3.INF
	for ch in sim.get_children():
		if ch is PhysicalBone3D:
			root_pos = (ch as PhysicalBone3D).global_position
			break
	sim.physical_bones_stop_simulation()
	sim.active = false
	return root_pos


static func get_focus_position(sim: PhysicalBoneSimulator3D, fallback: Vector3) -> Vector3:
	if sim == null or not is_instance_valid(sim):
		return fallback
	for ch in sim.get_children():
		if ch is PhysicalBone3D:
			var pb := ch as PhysicalBone3D
			var bn: String = String(pb.bone_name)
			if bn in ["Chest", "Hips", "Body", "Spine"]:
				return pb.global_position
	for ch in sim.get_children():
		if ch is PhysicalBone3D:
			return (ch as PhysicalBone3D).global_position
	return fallback


static func _basis_from_y(y_axis: Vector3) -> Basis:
	var y := y_axis.normalized()
	var ref := Vector3.FORWARD if absf(y.dot(Vector3.FORWARD)) < 0.92 else Vector3.RIGHT
	var x := y.cross(ref).normalized()
	var z := x.cross(y).normalized()
	return Basis(x, y, z)
