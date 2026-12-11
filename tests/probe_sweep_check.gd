extends SceneTree
# Sweep: walk camera positions over the whole level (every reachable spot in its bounds, 1 m apart,
# 0.5 m up) and check the grid probe never sits behind or inside a surface the camera can't see past
# (the probe then misses what the camera sees, and the low-res eye probe smears the gap in).
# Runs the project's main scene, so it works in a game too (prints CHECK PASS/FAIL):
#   <godot_console.exe> --headless --path . --script res://tests/probe_sweep_check.gd -- testbed
#   In a game: --path <game> --script <abs path>/tests/probe_sweep_check.gd
# Truth = the visible meshes (incl. collide = false ones like the flipped roof tiles and the stairs),
# baked into test-only colliders on layers 31/32 that the game's rays never see. Jolt never reports
# back-face hits on concave shapes, so layer 31 holds the same triangles flipped: both = any face.

const VIS_MASK := (1 << 31) | (1 << 30)
# shortcut: known spots per level, fail only if it gets worse; lower when fixing them, raise only
# for a reviewed level change. Levels not listed allow none.
const KNOWN_BAD := {testbed = 4}

var fails := []
var space: PhysicsDirectSpaceState3D
var _reach := PhysicsShapeQueryParameters3D.new()

func check(ok: bool, what: String) -> void:
	print("CHECK ", "ok   " if ok else "FAIL ", what)
	if not ok:
		fails.append(what)

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _crosses_surface(a: Vector3, b: Vector3) -> bool:
	var q := PhysicsRayQueryParameters3D.create(a, b, VIS_MASK)
	q.hit_back_faces = false
	return not space.intersect_ray(q).is_empty()

# Skip camera spots the spring arm can't reach: within 0.3 m of a collider (e.g. the 0.2 m slots
# between the east ledge's blocks), or inside something (a ray's first hit is a back face; in open
# air every ray meets a front face first). Nudged off the 2 m grout seams, where rays slip through.
func _reachable(p: Vector3) -> bool:
	_reach.transform = Transform3D(Basis(), p)
	if not space.intersect_shape(_reach, 1).is_empty():   # (1 = max results)
		return false
	p += Vector3(0.13, 0.0, 0.17)
	for d in [Vector3.UP, Vector3.DOWN, Vector3.LEFT, Vector3.RIGHT, Vector3.FORWARD, Vector3.BACK]:
		var q := PhysicsRayQueryParameters3D.create(p, p + d * 60.0, 1 << 30)   # flipped = back faces
		var hb := space.intersect_ray(q)
		if hb.is_empty():
			continue
		q.collision_mask = 1 << 31
		var hf := space.intersect_ray(q)
		if hf.is_empty() or p.distance_to(hf.position) > p.distance_to(hb.position) + 0.001:
			return false
	return true

func _initialize() -> void:
	var main_path: String = ProjectSettings.get_setting("application/run/main_scene")
	# Level name: the demo's two scenes, else the game's project folder (texel-test-<name> -> <name>).
	var level: String = ProjectSettings.globalize_path("res://").trim_suffix("/").get_file().trim_prefix("texel-test-")
	if main_path == "res://demo/main.tscn":
		level = "testbed" if "testbed" in OS.get_cmdline_user_args() else "courtyard"
	var main = load(main_path).instantiate()
	root.add_child(main)
	current_scene = main
	await process_frame   # TexelRenderer builds the render nodes in _ready
	var rig = main.get_node("TexelRenderer/ProbeRig")
	await _frames(3)   # TexelRenderer has moved characters to layer 4

	var faces := PackedVector3Array()
	for mi: MeshInstance3D in main.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null or not (mi.layers & TexelLayers.GAME) or mi.layers & TexelLayers.ALL_CHARACTERS or not mi.is_visible_in_tree():
			continue
		var xf := mi.global_transform
		for v in mi.mesh.get_faces():
			faces.append(xf * v)
	var flipped := faces.duplicate()
	for i in range(0, flipped.size(), 3):
		flipped[i + 1] = faces[i + 2]
		flipped[i + 2] = faces[i + 1]
	for pair in [[faces, 1 << 31], [flipped, 1 << 30]]:
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(pair[0])
		var body := StaticBody3D.new()
		body.collision_layer = pair[1]
		body.collision_mask = 0
		var cs := CollisionShape3D.new()
		cs.shape = shape
		body.add_child(cs)
		root.add_child(body)
	var sphere := SphereShape3D.new()
	sphere.radius = 0.3
	_reach.shape = sphere
	_reach.collision_mask = rig.VIEW_MASK   # what the spring arm collides with
	_reach.exclude = rig._char_rids
	await physics_frame
	await physics_frame
	space = root.get_world_3d().direct_space_state

	var box := AABB(faces[0], Vector3.ZERO)
	for v in faces:
		box = box.expand(v)
	print("%s: %d triangles, bounds %s" % [level, faces.size() / 3, box])
	var bad := {}   # probe cell -> camera positions
	var tested := 0
	var floor_seen := false
	for x in range(floori(box.position.x), ceili(box.end.x)):
		for z in range(floori(box.position.z), ceili(box.end.z)):
			for y in range(floori(box.position.y) * 2 + 2, ceili(box.end.y) * 2):
				var cp := Vector3(x + 0.57, y * 0.5 + 0.07, z + 0.43)   # off the grid lines faces sit on
				if not _reachable(cp):
					continue
				tested += 1
				# The test must be able to see a probe behind a surface, or a pass means nothing.
				floor_seen = floor_seen or _crosses_surface(cp, cp + Vector3.DOWN * 100.0)
				var o: Vector3 = rig.snap_origin(cp)
				if _crosses_surface(cp, o):
					bad[o] = bad.get(o, []) + [cp]
	check(floor_seen, "tester: a ray down from a camera spot hits the floor")
	var n := 0
	for o in bad:
		n += bad[o].size()
		print("  probe %s hidden from %d camera spots, e.g. %s" % [o, bad[o].size(), bad[o].slice(0, 3)])
	var known: int = KNOWN_BAD.get(level, 0)
	check(n <= known, "probe hidden from the camera at %d of %d camera spots (known: %d)" % [n, tested, known])

	print("CHECK PASS" if fails.is_empty() else "CHECK FAIL " + str(fails))
	quit(0 if fails.is_empty() else 1)
