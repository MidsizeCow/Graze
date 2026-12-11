extends SceneTree
# Generates res://demo/arena/courtyard.tscn from the KayKit / Poly Haven pieces.
# Run: <godot_console.exe> --headless --path . --script res://demo/arena/build_courtyard.gd
# Re-running overwrites it, so either tweak the layout here or hand-edit the scene, not both.

const K := "res://demo/assets/kaykit_dungeon/%s.glb"
const H := 24.0        # half-size of the square courtyard (walls sit on x/z = +-H)
const LEDGE_Y := 5.1   # top of the east ledge = top of the stairs mesh

var scene: Node3D
var world: Node3D
var shape_cache := {}
var rng := RandomNumberGenerator.new()

func _initialize() -> void:
	await process_frame
	rng.seed = 7
	scene = Node3D.new(); scene.name = "Courtyard"
	get_root().add_child(scene)
	_environment()
	world = _add(Node3D.new(), scene, "World")
	_floor()
	_walls()
	_east_ledge()
	_south_colonnade()
	_west_archway()
	_north_outside()
	_ruins()
	_foliage()
	_torches()
	get_root().remove_child(scene)   # so the mannequin doesn't run _ready() and bake runtime state into the scene
	_mannequin(Vector3(0, 0.05, -9))
	var ps := PackedScene.new()
	var err := ps.pack(scene)
	err = err if err != OK else ResourceSaver.save(ps, "res://demo/arena/courtyard.tscn")
	print("BUILD ", "OK" if err == OK else "FAILED %d" % err)
	scene.free()
	quit(err)

# ---------- helpers ----------

func _add(n: Node, parent: Node, nm := "") -> Node:
	if nm != "": n.name = nm
	parent.add_child(n, true)
	n.owner = scene
	return n

func _group(nm: String, parent: Node = null) -> Node3D:
	return _add(Node3D.new(), parent if parent else world, nm)

# Places a KayKit/Poly Haven model. collide = trimesh StaticBody (shape pre-scaled, body unscaled).
func piece(path: String, parent: Node3D, pos: Vector3, rot_y_deg := 0.0, scl := Vector3.ONE, collide := true, rot := Vector3.ZERO) -> Node3D:
	var inst: Node3D = load(path).instantiate()
	_add(inst, parent, path.get_file().get_basename())
	var basis := Basis.from_euler(Vector3(deg_to_rad(rot.x), deg_to_rad(rot_y_deg), deg_to_rad(rot.z)))
	inst.transform = Transform3D(basis.scaled_local(scl), pos)
	if collide:
		var body: StaticBody3D = _add(StaticBody3D.new(), inst.get_parent(), inst.name + "_col")
		body.transform = Transform3D(basis, pos)
		var cs: CollisionShape3D = _add(CollisionShape3D.new(), body, "Shape")
		cs.shape = _trimesh(path, inst, scl)
	return inst

# Free-standing pieces that dither out near the camera (render/mood.gd, see-through).
func _see_through(inst: Node3D) -> void:
	inst.get_parent().get_node(NodePath(String(inst.name) + "_col")).add_to_group("camera_see_through", true)

# Collider on physics layer 2 only: the camera spring arm and the probe rig's rays see it, the
# characters don't (they keep mask 1). For pieces walked some other way (stairs = ramp box) or
# out of reach (roof, decor) that would otherwise hide the probe from the camera.
const VIEW_LAYER := 2

func _view_blocker(inst: Node3D, path: String, scl := Vector3.ONE) -> void:
	var body: StaticBody3D = _add(StaticBody3D.new(), inst.get_parent(), inst.name + "_view")
	body.transform = Transform3D(inst.transform.basis.orthonormalized(), inst.transform.origin)
	body.collision_layer = VIEW_LAYER
	body.collision_mask = 0
	var cs: CollisionShape3D = _add(CollisionShape3D.new(), body, "Shape")
	cs.shape = _trimesh(path, inst, scl)

func _trimesh(path: String, inst: Node3D, scl: Vector3) -> Shape3D:
	var key := path + str(scl)
	if not shape_cache.has(key):
		var faces := PackedVector3Array()
		for m: MeshInstance3D in inst.find_children("*", "MeshInstance3D", true, false):
			var xf := Transform3D(Basis.from_scale(scl), Vector3.ZERO) * (inst.global_transform.affine_inverse() * m.global_transform)
			for v in m.mesh.get_faces():
				faces.append(xf * v)
		var s := ConcavePolygonShape3D.new()
		s.set_faces(faces)
		shape_cache[key] = s
	return shape_cache[key]

func _box_body(parent: Node, nm: String, xf: Transform3D, size: Vector3) -> void:
	var body: StaticBody3D = _add(StaticBody3D.new(), parent, nm)
	body.transform = xf
	var cs: CollisionShape3D = _add(CollisionShape3D.new(), body, "Shape")
	cs.shape = _box(size)

func _box(size: Vector3) -> BoxShape3D:
	var b := BoxShape3D.new(); b.size = size
	return b

func _mesh_of(path: String) -> Mesh:
	var inst: Node3D = load(path).instantiate()
	var m: Mesh = inst.find_children("*", "MeshInstance3D", true, false)[0].mesh
	inst.free()
	return m

# All copies of one tile merged into a single mesh (one draw call), saved next to the scene.
# Not a MultiMesh: headless Godot drops MultiMesh transforms on save.
func _multimesh(nm: String, parent: Node, path: String, xforms: Array) -> void:
	var src := _mesh_of(path)
	var st := SurfaceTool.new()
	for xf in xforms:
		st.append_from(src, 0, xf)
	st.set_material(src.surface_get_material(0))
	var mesh := st.commit()
	var file := "res://demo/arena/meshes/%s.tres" % nm.to_snake_case()   # text, so the demo folder can move
	DirAccess.make_dir_recursive_absolute("res://demo/arena/meshes")
	ResourceSaver.save(mesh, file)
	var mi: MeshInstance3D = _add(MeshInstance3D.new(), parent, nm)
	mi.mesh = load(file)

# A wall run along one side. side: "N","S","E","W". kinds: one piece name per 4 m slot (12 slots), "" = gap.
func _wall_run(side: String, kinds: Array) -> void:
	var g := _group("Wall" + side)
	for i in kinds.size():
		if kinds[i] == "": continue
		var t := -H + 2.0 + i * 4.0
		var pos: Vector3; var ry: float
		match side:
			"N": pos = Vector3(t, 0, -H); ry = 0
			"S": pos = Vector3(-t, 0, H); ry = 180
			"E": pos = Vector3(H, 0, t); ry = -90
			"W": pos = Vector3(-H, 0, -t); ry = 90
		piece(K % kinds[i], g, pos, ry)

# ---------- layout ----------

func _environment() -> void:
	# Live values come from the active RenderSettings (addons/texel_renderer/mood.gd applies them each frame).
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = load("res://addons/texel_renderer/shaders/night_sky.gdshader")
	var sky := Sky.new(); sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_64
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.16, 0.14, 0.32)
	env.ambient_light_energy = 0.35
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.glow_enabled = true
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.015
	env.sdfgi_enabled = true
	var we: WorldEnvironment = _add(WorldEnvironment.new(), scene, "WorldEnvironment")
	we.environment = env
	# Moon: north-west, low enough to be on screen. The sky shader draws the disc at this light's direction.
	var moon: DirectionalLight3D = _add(DirectionalLight3D.new(), scene, "Moon")
	moon.rotation_degrees = Vector3(-30, 35, 0)
	moon.light_color = Color(0.6, 0.68, 1.0)
	moon.light_energy = 0.5
	moon.shadow_enabled = true

func _floor() -> void:
	var tiles := []; var dirt := []
	for ix in 12:
		for iz in 12:
			var p := Vector3(-H + 2 + ix * 4, 0, -H + 2 + iz * 4)
			var xf := Transform3D(Basis(Vector3.UP, PI * 0.5 * rng.randi_range(0, 3)), p)
			(dirt if rng.randf() < 0.18 else tiles).append(xf)
	_multimesh("Floor", world, K % "floor_tile_large", tiles)
	_multimesh("FloorDirt", world, K % "floor_dirt_large", dirt)
	_box_body(world, "FloorBody", Transform3D(Basis(), Vector3(0, -0.45, 0)), Vector3(2 * H + 2, 1.0, 2 * H + 2))  # top at y=0.05 = tile top

func _walls() -> void:
	var a := "wall"; var c := "wall_cracked"; var b := "wall_broken"; var p := "wall_pillar"
	_wall_run("N", [a, c, p, "", "", "", "", a, b, a, p, c])         # gap x -12..4 = low wall (see _north_outside)
	_wall_run("S", [c, a, p, a, a, c, a, a, p, a, c, a])
	_wall_run("E", [a, p, c, a, b, a, a, c, a, p, a, a])
	_wall_run("W", [a, c, p, a, b, "", a, c, p, a, b, a])               # slot 5 = archway, see _west_archway
	var g := _group("Corners")
	for x in [-H, H]:
		for z in [-H, H]:
			piece(K % "pillar", g, Vector3(x, 0, z))

# Raised walkway along the east wall, reached by stairs from the south. Also the main "overhang" stress test from below.
func _east_ledge() -> void:
	var g := _group("EastLedge")
	var sy := LEDGE_Y / 2.0
	for x in [22.9, 20.7]:
		for i in 6:
			piece(K % "floor_foundation_allsides", g, Vector3(x, 0, -5.5 + i * 2.2), 0, Vector3(1, sy, 1))
	# Stairs mesh: top edge at local z=0, foot at z=4. Stretched to a 38 deg slope the controller can climb.
	_view_blocker(piece(K % "stairs", g, Vector3(21.8, 0, 6.6), 0, Vector3(0.88, 1, 1.6), false), K % "stairs", Vector3(0.88, 1, 1.6))
	var run := 4.0 * 1.6
	var ang := atan2(LEDGE_Y, run)
	var len := sqrt(run * run + LEDGE_Y * LEDGE_Y)
	var xf := Transform3D(Basis(Vector3.RIGHT, ang), Vector3(21.8, LEDGE_Y * 0.5, 6.6 + run * 0.5))
	xf.origin -= xf.basis.y * 0.15   # sink the ramp so its top face runs along the step noses
	_box_body(g, "StairsRamp", xf, Vector3(4.4, 0.3, len))
	# Low parapet on the open side of the ledge.
	for z in [-4.4, 0.0, 4.4]:
		piece(K % "barrier", g, Vector3(19.7, LEDGE_Y, z), 90, Vector3(1.1, 1, 1))

# Covered walkway: pillars carrying a stone roof against the south wall.
func _south_colonnade() -> void:
	var g := _group("SouthColonnade")
	for i in 5:
		var x := -12.0 + i * 6.0
		_see_through(piece(K % ("pillar_decorated" if i % 2 == 0 else "pillar"), g, Vector3(x, 0, 19.5), 180))
	for i in 8:
		piece(K % "floor_tile_large", g, Vector3(-14 + i * 4, 4.0, 21.5), 0, Vector3(1, 3, 1))
		piece(K % "floor_tile_large", g, Vector3(-14 + i * 4, 4.0, 21.5), 0, Vector3(1, 3, 1), false, Vector3(180, 0, 0))  # tiles have no underside
	# The tiles' trimesh only faces up, so from below the camera and probe saw straight through:
	# one closed box over the whole slab (y 3.7-4.3) stops the spring arm and the probe under it.
	var roof: StaticBody3D = _add(StaticBody3D.new(), g, "RoofBody")
	var rs: CollisionShape3D = _add(CollisionShape3D.new(), roof, "Shape")
	rs.shape = _box(Vector3(32, 0.6, 4))
	roof.position = Vector3(0, 4.0, 21.5)
	roof.collision_layer = VIEW_LAYER
	roof.collision_mask = 0

# See-through arch in the west wall with a small walled alcove behind it.
func _west_archway() -> void:
	var g := _group("WestArchway")
	piece(K % "wall_doorway_sides", g, Vector3(-H, 0, 2), 90)
	var tiles := []
	for z in [0.0, 4.0]:
		tiles.append(Transform3D(Basis(), Vector3(-H - 2.5, 0, z)))
	_multimesh("AlcoveFloor", g, K % "floor_dirt_large", tiles)
	_box_body(g, "AlcoveFloorBody", Transform3D(Basis(), Vector3(-H - 2.5, -0.45, 2)), Vector3(5, 1, 8))
	piece(K % "wall", g, Vector3(-H - 5, 0, 0), 90)
	piece(K % "wall", g, Vector3(-H - 5, 0, 4), 90)
	piece(K % "wall_half", g, Vector3(-H - 2.5, 0, -2), 0, Vector3(1.25, 1, 1))
	piece(K % "wall_half", g, Vector3(-H - 2.5, 0, 6), 180, Vector3(1.25, 1, 1))
	_view_blocker(piece(K % "banner_red", g, Vector3(-H - 4.4, 0.3, 2), 90, Vector3.ONE, false), K % "banner_red")

# Low wall you can see over, with a ruined yard beyond it (not walkable, the barrier blocks it).
func _north_outside() -> void:
	var g := _group("NorthOutside")
	for i in 4:
		piece(K % "barrier_column", g, Vector3(-10 + i * 4, 0, -H), 0)
	var tiles := []
	for ix in 5:
		for iz in 3:
			tiles.append(Transform3D(Basis(Vector3.UP, PI * 0.5 * (ix + iz)), Vector3(-14 + ix * 4, 0, -H - 2 - iz * 4)))
	_multimesh("OutsideDirt", g, K % "floor_dirt_large_rocky", tiles)
	for i in 5:
		piece(K % ("wall_broken" if i % 2 else "wall"), g, Vector3(-14 + i * 4, 0, -H - 12), 0)
	piece(K % "rubble_large", g, Vector3(-7, 0, -H - 6), 20)
	piece(K % "column", g, Vector3(-1, 0, -H - 4), 0)

# Broken pillars and rubble around the edge of the combat circle (all at radius >= 19 m).
func _ruins() -> void:
	var g := _group("Ruins")
	_see_through(piece(K % "column", g, Vector3(-19, 0, -13)))   # snapped-off stub
	_see_through(piece(K % "column", g, Vector3(14, 0, -19.5), 0, Vector3(1, 1.6, 1)))
	_see_through(piece(K % "pillar", g, Vector3(-15, 0, -19)))
	piece(K % "pillar", g, Vector3(-20.5, 0.75, -18), 30, Vector3.ONE, true, Vector3(0, 0, 90))  # fallen pillar
	piece(K % "rubble_half", g, Vector3(18, 0, -17), -40)
	piece(K % "rubble_half", g, Vector3(-20, 0, 16), 120)
	piece(K % "floor_tile_large_rocks", g, Vector3(10, 0, -21), 0, Vector3.ONE, false)
	piece(K % "floor_tile_large_rocks", g, Vector3(-20, 0, 8), 90, Vector3.ONE, false)

func _foliage() -> void:
	var g := _group("Foliage", scene)   # decoration only: no collision, not part of the navmesh
	var shrub := "res://demo/assets/polyhaven/shrub_02/shrub_02_1k.gltf"
	var fern := "res://demo/assets/polyhaven/fern_02/fern_02_1k.gltf"
	for p in [Vector3(-22, 0, -21), Vector3(21.5, 0, -21.5), Vector3(-22, 0, 12), Vector3(-17, 0, -22.3),
			Vector3(17, 0, 22), Vector3(-6, 0, -H - 3), Vector3(4, 0, -H - 8), Vector3(-12, 0, -H - 9)]:
		piece(shrub, g, p, rng.randf_range(0, 360), Vector3.ONE * rng.randf_range(0.35, 0.5), false)
	for p in [Vector3(-22.5, 0, -16), Vector3(-21, 0, -8), Vector3(-22.5, 0, 18), Vector3(-15, 0, 22.5),
			Vector3(3, 0, 22.8), Vector3(19, 0, 18.5), Vector3(22.5, 0, 17), Vector3(18.5, 0, -12),
			Vector3(9, 0, -22.5), Vector3(-26, 0, 5), Vector3(-2, 0, -H - 2), Vector3(-10, 0, -H - 2.5)]:
		piece(fern, g, p, rng.randf_range(0, 360), Vector3.ONE * rng.randf_range(1.0, 1.6), false)
	for p in [Vector3(-14, 0, -14), Vector3(13, 0, 14.5), Vector3(-19, 0, 2)]:
		piece(K % "floor_dirt_small_weeds", g, p, rng.randf_range(0, 360), Vector3.ONE, false)

# 9 torch lights (group "brazier") with emissive flames. Colour, range and flicker are live in the RenderSettings.
func _torches() -> void:
	var g := _group("Torches", scene)
	var wall_y := 2.5
	var mounted := [  # position on the wall face, facing direction (deg)
		[Vector3(14, wall_y, -H + 0.5), 0], [Vector3(-12, wall_y, H - 0.5), 180], [Vector3(12, wall_y, H - 0.5), 180],
		[Vector3(-H + 0.5, wall_y, -1.5), 90], [Vector3(-H + 0.5, wall_y, 5.5), 90], [Vector3(H - 0.5, wall_y, -14), -90]]
	var standing := [Vector3(21.8, LEDGE_Y, -4), Vector3(18.6, 0, 14.5), Vector3(-8, 0, -H - 5)]
	var i := 0
	for m in mounted:
		var t := piece(K % "torch_mounted", g, m[0], m[1], Vector3.ONE, false)
		_view_blocker(t, K % "torch_mounted")
		_light(g, i, t.transform * Vector3(0, 0.75, 0.45)); i += 1
	for p in standing:
		var t := piece(K % "torch_lit", g, p + Vector3(0, 0.4, 0), 0, Vector3(1.4, 1.4, 1.4), false)
		_view_blocker(t, K % "torch_lit", Vector3(1.4, 1.4, 1.4))
		_light(g, i, t.transform * Vector3(0, 0.8, 0)); i += 1

func _light(parent: Node, i: int, pos: Vector3) -> void:
	var l: OmniLight3D = _add(OmniLight3D.new(), parent, "Light%d" % i)
	l.position = pos
	l.light_color = Color("ff8a3c")
	l.light_energy = 2.5
	l.omni_range = 8.0
	l.shadow_enabled = true
	l.add_to_group("brazier", true)   # render/mood.gd drives colour/energy/flicker
	var flame: MeshInstance3D = _add(MeshInstance3D.new(), l, "Flame")
	var m := SphereMesh.new(); m.radius = 0.09; m.height = 0.32; m.radial_segments = 6; m.rings = 3
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("ffb347")
	mat.emission_enabled = true
	mat.emission = Color("ff8a3c")
	mat.emission_energy_multiplier = 4.0
	m.material = mat
	flame.mesh = m
	flame.position = Vector3(0, -0.05, 0)
	flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF   # don't block its own light

# A posed, idling character (group "enemies") so the character render path has something to draw.
func _mannequin(pos: Vector3) -> void:
	var m: Node3D = _add(load("res://demo/arena/mannequin.tscn").instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE), scene, "Mannequin")
	m.transform = Transform3D(Basis(Vector3.UP, PI), pos)
