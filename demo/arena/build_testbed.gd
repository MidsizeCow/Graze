extends "res://demo/arena/build_courtyard.gd"
# Generates res://demo/arena/testbed.tscn: rooms for testing the texel-splat renderer.
# Run: <godot_console.exe> --headless --path . --script res://demo/arena/build_testbed.gd
# Play it: <godot.exe> --path . -- testbed   (or F1 debug panel > "Testbed rooms").
# Reuses the courtyard builder's helpers (piece, _box_body, _multimesh, _light, _view_blocker...).
#
# Layout (floor y = 0.05, rooms open south onto the moonlit hub at z = 0..16):
#   Dark room      x -24..-16, z -8..0     ceiling 3.2   one wall torch, near-black otherwise
#   Light room     x  -6..6,   z -12..0    ceiling 5.0   red / green / blue omnis, white spot, a hot light
#   Corridor       x  16..18,  z -12..0    ceilings 3.0 / 3.5 / 4.0 (straddle the probe's 1 m steps),
#                                          2.6 m arch at the door
#   Stair hall     x  15..19,  z -22..-12  stairs up 2 m to a landing, a 0.5 m step down, ceiling 5.5
# Ambient light is global (render_settings), so even the dark room is never pitch black.

const WALL := Color(0.42, 0.4, 0.38)
const CEIL := Color(0.3, 0.28, 0.27)
const STONE := Color(0.46, 0.43, 0.39)
var _mats := {}

func _initialize() -> void:
	await process_frame
	rng.seed = 7
	scene = Node3D.new(); scene.name = "Testbed"
	get_root().add_child(scene)
	_environment()
	world = _add(Node3D.new(), scene, "World")
	_tb_floor()
	_hub()
	_dark_room()
	_light_room()
	_corridor()
	get_root().remove_child(scene)
	_mannequin(Vector3(0, 0.05, 4))
	var ps := PackedScene.new()
	var err := ps.pack(scene)
	err = err if err != OK else ResourceSaver.save(ps, "res://demo/arena/testbed.tscn")
	print("BUILD ", "OK" if err == OK else "FAILED %d" % err)
	scene.free()
	quit(err)

# A visible box with a matching collider (layer 1). bottom-centre origin is easier to place
# rooms with, so pos is the centre of the bottom face.
func _block(parent: Node, nm: String, pos: Vector3, size: Vector3, color := WALL) -> void:
	var mi: MeshInstance3D = _add(MeshInstance3D.new(), parent, nm)
	var m := BoxMesh.new(); m.size = size
	if not _mats.has(color):
		var mat := StandardMaterial3D.new()
		mat.albedo_color = color
		mat.roughness = 0.9
		_mats[color] = mat
	m.material = _mats[color]
	mi.mesh = m
	mi.position = pos + Vector3(0, size.y * 0.5, 0)
	_box_body(parent, nm + "_col", Transform3D(Basis(), mi.position), size)

# Four 0.5 m walls round the inner rect x0..x1, z0..z1 (height h), a door in the south wall
# (x dx0..dx1, dh high) and a ceiling slab on top (bottom at h).
func _room(g: Node, x0: float, x1: float, z0: float, z1: float, h: float, dx0: float, dx1: float, dh: float) -> void:
	var cx := (x0 + x1) * 0.5; var cz := (z0 + z1) * 0.5
	_block(g, "WallN", Vector3(cx, 0, z0 - 0.25), Vector3(x1 - x0 + 1, h, 0.5))
	_block(g, "WallW", Vector3(x0 - 0.25, 0, cz), Vector3(0.5, h, z1 - z0))
	_block(g, "WallE", Vector3(x1 + 0.25, 0, cz), Vector3(0.5, h, z1 - z0))
	_block(g, "WallS_L", Vector3((x0 - 0.5 + dx0) * 0.5, 0, z1 + 0.25), Vector3(dx0 - x0 + 0.5, h, 0.5))
	_block(g, "WallS_R", Vector3((dx1 + x1 + 0.5) * 0.5, 0, z1 + 0.25), Vector3(x1 + 0.5 - dx1, h, 0.5))
	_block(g, "Lintel", Vector3((dx0 + dx1) * 0.5, dh, z1 + 0.25), Vector3(dx1 - dx0, h - dh, 0.5))
	_block(g, "Ceiling", Vector3(cx, h, cz), Vector3(x1 - x0 + 1, 0.3, z1 - z0 + 1), CEIL)

func _wall_torch(g: Node, i: int, pos: Vector3, facing_deg: float) -> void:
	var t := piece(K % "torch_mounted", g, pos, facing_deg, Vector3.ONE, false)
	_view_blocker(t, K % "torch_mounted")
	_light(g, i, t.transform * Vector3(0, 0.75, 0.45))

func _omni(g: Node, nm: String, pos: Vector3, color: Color, energy: float, rng_m: float, shadow := true) -> void:
	var l: OmniLight3D = _add(OmniLight3D.new(), g, nm)   # not in group "brazier": mood.gd leaves it alone
	l.position = pos
	l.light_color = color
	l.light_energy = energy
	l.omni_range = rng_m
	l.shadow_enabled = shadow

func _tb_floor() -> void:
	var tiles := []
	for ix in 15:
		for iz in 11:
			tiles.append(Transform3D(Basis(Vector3.UP, PI * 0.5 * rng.randi_range(0, 3)), Vector3(-28 + ix * 4, 0, -24 + iz * 4)))
	_multimesh("TestbedFloor", world, K % "floor_tile_large", tiles)
	_box_body(world, "FloorBody", Transform3D(Basis(), Vector3(0, -0.45, -4)), Vector3(62, 1.0, 46))  # top at y=0.05
	var g := _group("Bounds")   # low outer walls: keep the player in, let the moon in
	_block(g, "N", Vector3(0, 0, -26.25), Vector3(61, 2.5, 0.5))
	_block(g, "S", Vector3(0, 0, 18.25), Vector3(61, 2.5, 0.5))
	_block(g, "W", Vector3(-30.25, 0, -4), Vector3(0.5, 2.5, 44))
	_block(g, "E", Vector3(30.25, 0, -4), Vector3(0.5, 2.5, 44))

# Moonlit outdoor reference: a standing brazier, pillars and a tall wall casting moon shadow.
func _hub() -> void:
	var g := _group("Hub")
	var t := piece(K % "torch_lit", g, Vector3(-4, 0.4, 8), 0, Vector3(1.4, 1.4, 1.4), false)
	_view_blocker(t, K % "torch_lit", Vector3(1.4, 1.4, 1.4))
	_light(g, 0, t.transform * Vector3(0, 0.8, 0))
	piece(K % "pillar", g, Vector3(6, 0, 6))
	piece(K % "pillar_decorated", g, Vector3(10, 0, 9))
	piece(K % "rubble_half", g, Vector3(-9, 0, 12), 40)
	piece(K % "wall", g, Vector3(-12, 0, 14), 0)

func _dark_room() -> void:
	var g := _group("DarkRoom")
	_room(g, -24, -16, -8, 0, 3.2, -21, -19, 2.4)
	_wall_torch(g, 1, Vector3(-20, 2.0, -8), 0)   # the one light, on the north wall
	piece(K % "pillar", g, Vector3(-18, 0, -4))    # something to cast a long shadow
	piece(K % "rubble_half", g, Vector3(-22.5, 0, -2), 70)
	_view_blocker(piece(K % "banner_red", g, Vector3(-24, 0.3, -4), 90, Vector3.ONE, false), K % "banner_red")

func _light_room() -> void:
	var g := _group("LightRoom")
	_room(g, -6, 6, -12, 0, 5.0, -1.5, 1.5, 3.0)
	piece(K % "pillar", g, Vector3(-3, 0, -6))
	piece(K % "pillar_decorated", g, Vector3(3, 0, -6))
	piece(K % "column", g, Vector3(0, 0, -9.5))
	_omni(g, "Red", Vector3(-4, 3, -3), Color(1, 0.15, 0.1), 3.0, 7.0)
	_omni(g, "Green", Vector3(4, 3, -3), Color(0.2, 1, 0.25), 3.0, 7.0)
	_omni(g, "Blue", Vector3(0, 3.5, -10.5), Color(0.25, 0.4, 1), 4.0, 8.0)
	_omni(g, "Hot", Vector3(4.5, 1.0, -10.5), Color(1, 0.95, 0.8), 16.0, 4.0)
	var s: SpotLight3D = _add(SpotLight3D.new(), g, "Spot")
	s.position = Vector3(0, 4.8, -6)
	s.rotation_degrees = Vector3(-90, 0, 0)   # straight down
	s.light_energy = 10.0
	s.spot_range = 8.0
	s.spot_angle = 25.0
	s.shadow_enabled = true

func _corridor() -> void:
	var g := _group("Corridor")
	# 2 m hall, walls up to 4.6 m; ceiling slabs all top out at 4.6 so the steps leave no gaps.
	_block(g, "WallW", Vector3(15.75, 0, -6), Vector3(0.5, 4.6, 12))
	_block(g, "WallE", Vector3(18.25, 0, -6), Vector3(0.5, 4.6, 12))
	for seg in [[3.0, -2.0], [3.5, -6.0], [4.0, -10.0]]:
		# Slabs sit between the walls: 3 m wide they overlapped them and their shared faces z-fought.
		_block(g, "Ceiling%.1f" % seg[0], Vector3(17, seg[0], seg[1]), Vector3(2, 4.6 - seg[0], 4), CEIL)
	_block(g, "Arch", Vector3(17, 2.6, -0.25), Vector3(2, 0.4, 0.5))
	_wall_torch(g, 2, Vector3(18, 2.0, -6), -90)

	# Stair hall: stairs up 2 m (z -12 -> -16), landing, 0.5 m step down to the back wall.
	_block(g, "HallW", Vector3(14.75, 0, -17), Vector3(0.5, 5.8, 10))
	_block(g, "HallE", Vector3(19.25, 0, -17), Vector3(0.5, 5.8, 10))
	_block(g, "HallN", Vector3(17, 0, -22.25), Vector3(5, 5.8, 0.5))
	_block(g, "HallS_L", Vector3(15.25, 0, -11.75), Vector3(0.5, 5.8, 0.5))
	_block(g, "HallS_R", Vector3(18.75, 0, -11.75), Vector3(0.5, 5.8, 0.5))
	_block(g, "HallLintel", Vector3(17, 4.6, -11.75), Vector3(3, 1.2, 0.5))
	_block(g, "HallCeiling", Vector3(17, 5.5, -17), Vector3(5, 0.3, 11), CEIL)
	var rise := 2.0; var run := 4.0
	_view_blocker(piece(K % "stairs", g, Vector3(17, 0, -16), 0, Vector3(0.8, rise / LEDGE_Y, run / 4.0), false), K % "stairs", Vector3(0.8, rise / LEDGE_Y, run / 4.0))
	var ang := atan2(rise, run)   # walkable ramp under the step noses, as in the courtyard
	var xf := Transform3D(Basis(Vector3.RIGHT, ang), Vector3(17, rise * 0.5, -16 + run * 0.5))
	xf.origin -= xf.basis.y * 0.15
	_box_body(g, "StairsRamp", xf, Vector3(4.0, 0.3, sqrt(run * run + rise * rise)))
	_block(g, "Landing", Vector3(17, 0, -18), Vector3(4, rise, 4), STONE)
	_block(g, "StepDown", Vector3(17, 0, -21), Vector3(4, rise - 0.5, 2), STONE)
	# At the foot of the stairs: from behind them it left the step fronts ambient-only (a flat wall from afar).
	_wall_torch(g, 3, Vector3(15, 2.6, -13.5), 90)
