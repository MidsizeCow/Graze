extends Node
class_name AnimStepper
# Stepped animation (Phase 7): character meshes only take a new pose anim_step_fps times a second.
# Gameplay is untouched: each character's real Skeleton3D keeps animating every frame and still
# carries the BoneAttachment3D weapons + hitboxes (hit windows come from animation method tracks).
# Skinned meshes are re-pointed to a "display" copy of the skeleton that receives the real pose
# on each step. Meshes under bone attachments (weapons) go top_level and are re-placed relative
# to the display skeleton on each step, so the sword stays in the stepped hand while its hitbox
# (the parent Area3D) keeps following the real hand. Movement stays smooth: the display skeleton
# is a sibling of the real one, so it moves with the character every frame.

var S: RenderSettings = RenderSettings.active()

var _rigs := {}   # real Skeleton3D -> display Skeleton3D (null until built)
var _held := {}   # attached GeometryInstance3D -> {local, rel}: rel = pose relative to the display skeleton
var _t := 0.0

func _ready() -> void:
	process_priority = 1000   # after animation has posed the real skeleton
	get_tree().node_added.connect(_register)
	for n in get_tree().root.find_children("*", "Skeleton3D", true, false):
		_register(n)

func _register(n: Node) -> void:
	if n is Skeleton3D and not n.has_meta("display") and TexelRenderer.is_mover(n):
		_rigs[n] = null

func _process(delta: float) -> void:
	var tick := true
	if S.anim_step_fps > 0:
		_t += delta   # scaled by time_scale, so hitstop and slow-mo slow the steps too
		var step := 1.0 / S.anim_step_fps
		tick = _t >= step
		if tick:
			_t = fmod(_t, step)
	var seen := {}
	# Untyped: a freed skeleton can't be assigned to a typed variable (SCRIPT ERROR every frame, the
	# erase below never ran). Freed ones are dropped first; `real` is a live Skeleton3D after that.
	for real in _rigs.keys():
		if not is_instance_valid(real):
			_rigs.erase(real)
			continue
		var disp: Skeleton3D = _rigs[real]
		var fresh := disp == null
		if fresh:
			disp = _make_display(real)
			_rigs[real] = disp
		disp.transform = real.transform
		for mi: MeshInstance3D in real.get_parent().find_children("*", "MeshInstance3D", true, false):
			if mi.skin and mi.get_node_or_null(mi.skeleton) == real:
				mi.skeleton = mi.get_path_to(disp)
		if tick or fresh:
			for i in real.get_bone_count():
				disp.set_bone_pose_position(i, real.get_bone_pose_position(i))
				disp.set_bone_pose_rotation(i, real.get_bone_pose_rotation(i))
				disp.set_bone_pose_scale(i, real.get_bone_pose_scale(i))
		for att in real.get_children():
			if att is BoneAttachment3D:
				for v: GeometryInstance3D in att.find_children("*", "GeometryInstance3D", true, false):
					seen[v] = true
					_place(v, att, real, disp, tick)
	# Visuals that left an attachment (unequipped, dropped) go back to normal.
	for v in _held.keys():
		if not seen.has(v):
			if is_instance_valid(v):
				v.top_level = false
				v.transform = _held[v].local
			_held.erase(v)

func _make_display(real: Skeleton3D) -> Skeleton3D:
	var d := Skeleton3D.new()
	d.name = real.name + "Display"
	d.set_meta("display", true)
	for i in real.get_bone_count():
		d.add_bone(real.get_bone_name(i))
	for i in real.get_bone_count():
		d.set_bone_parent(i, real.get_bone_parent(i))
		d.set_bone_rest(i, real.get_bone_rest(i))
	d.motion_scale = real.motion_scale
	real.add_sibling(d)
	return d

func _place(v: GeometryInstance3D, att: BoneAttachment3D, real: Skeleton3D, disp: Skeleton3D, tick: bool) -> void:
	var h: Dictionary = _held.get(v, {})
	if h.is_empty():
		h = {local = v.transform, rel = Transform3D()}
		_held[v] = h
		v.top_level = true
		tick = true
	if tick:
		# Exact pose from the real bone (not att.global_transform, which may lag a frame).
		var parent_in_att: Transform3D = att.global_transform.affine_inverse() * v.get_parent().global_transform
		var exact: Transform3D = real.global_transform * real.get_bone_global_pose(att.bone_idx) * parent_in_att * h.local
		h.rel = disp.global_transform.affine_inverse() * exact
	v.global_transform = disp.global_transform * h.rel
