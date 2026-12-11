extends SceneTree
# Static world changes at runtime re-capture the probes; moving things don't.
# Run: <godot_console.exe> --headless --path . --script res://tests/world_change_check.gd   (prints CHECK PASS/FAIL)

var fails := []

func check(ok: bool, what: String) -> void:
	print("CHECK ", "ok   " if ok else "FAIL ", what)
	if not ok:
		fails.append(what)

func _initialize() -> void:
	var main = load("res://demo/main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	await process_frame
	var tr: TexelRenderer = main.get_node("TexelRenderer")
	var rig = main.get_node("TexelRenderer/ProbeRig")
	rig.S.flicker_amount = 0.0   # flickering braziers make the grid capture live
	rig.S.flicker_hue = 0.0
	for i in 60: await process_frame   # first capture done, settle back to 0
	check(rig._settle == 0, "settled after start (%d)" % rig._settle)

	var mi := MeshInstance3D.new()
	mi.mesh = BoxMesh.new()
	var mat := StandardMaterial3D.new()
	mat.roughness = 0.2
	mi.mesh.material = mat
	main.add_child(mi)
	check(rig._settle > 0, "static mesh added: re-capture")
	var m := mi.get_active_material(0) as BaseMaterial3D
	check(m != mat and m.specular_mode == BaseMaterial3D.SPECULAR_DISABLED, "added mesh made matte")

	for i in 40: await process_frame
	mi.queue_free()
	await process_frame
	check(rig._settle > 0, "static mesh removed: re-capture")

	for i in 40: await process_frame
	var mover := Node3D.new()
	mover.add_to_group(&"texel_dynamic")
	var mm := MeshInstance3D.new()
	mm.mesh = BoxMesh.new()
	mover.add_child(mm)
	main.add_child(mover)
	check(rig._settle == 0 and mm.layers == TexelLayers.CHARACTERS, "mover added: no re-capture, character layer")
	mover.queue_free()
	await process_frame
	check(rig._settle == 0, "mover removed: no re-capture")

	tr.recapture()
	check(rig._settle > 0, "recapture() re-captures")

	# The game changing its environment at runtime (any property, not just mood.gd's): the captures follow.
	for i in 40: await process_frame
	var wenv: Environment = rig._world_env
	wenv.adjustment_enabled = true
	wenv.adjustment_brightness = 1.3
	wenv.ssao_enabled = true
	await process_frame
	check(rig.capture_env.adjustment_enabled and is_equal_approx(rig.capture_env.adjustment_brightness, 1.3) and rig._settle > 0, "world environment change: captures follow and re-capture")
	check(not rig.capture_env.ssao_enabled, "screen-space effects stay off in captures")
	wenv.adjustment_enabled = false
	wenv.ssao_enabled = false

	# Scripted nodes that move are found by themselves (a car moved by its script, like Kenney Racing).
	var mover_script := GDScript.new()
	mover_script.source_code = "extends Node3D\nvar move := false\nfunc _process(d): if move: position.x += d\n"
	mover_script.reload()
	var car := Node3D.new()
	car.set_script(mover_script)
	var car_mesh := MeshInstance3D.new()
	car_mesh.mesh = BoxMesh.new()
	car.add_child(car_mesh)
	var still := Node3D.new()
	still.set_script(mover_script)
	var still_mesh := MeshInstance3D.new()
	still_mesh.mesh = BoxMesh.new()
	still.add_child(still_mesh)
	# A script that places its node in _ready (a torch snapping to its wall) hasn't moved: it stays static.
	var place_script := GDScript.new()
	place_script.source_code = "extends Node3D\nfunc _ready(): position = Vector3(3, 0, 0)\n"
	place_script.reload()
	var placed := Node3D.new()
	placed.set_script(place_script)
	var placed_mesh := MeshInstance3D.new()
	placed_mesh.mesh = BoxMesh.new()
	placed.add_child(placed_mesh)
	main.add_child(car)
	main.add_child(still)
	main.add_child(placed)
	for i in 40: await process_frame
	check(car_mesh.layers == 1 and still_mesh.layers == 1, "scripted nodes start as static world")
	check(placed_mesh.layers == 1 and not placed.is_in_group(&"texel_dynamic"), "scripted node placed in its _ready stays static")
	car.move = true
	for i in 3: await process_frame
	check(car_mesh.layers == TexelLayers.CHARACTERS and car.is_in_group(&"texel_dynamic"), "scripted node that moved became a mover")
	check(rig._settle > 0, "promoting it re-captures (the probes still held it)")
	check(still_mesh.layers == 1, "scripted node that stays put stays static")
	var late := MeshInstance3D.new()
	late.mesh = BoxMesh.new()
	car.add_child(late)
	check(late.layers == TexelLayers.CHARACTERS, "mesh added under a promoted mover is a mover")

	# A script that moves its child, not itself (Kenney Racing: Vehicle moves $Container).
	var parent_script := GDScript.new()
	parent_script.source_code = "extends Node3D
var move := false
func _process(d): if move: $Container.position.x += d
"
	parent_script.reload()
	var vehicle := Node3D.new()
	vehicle.set_script(parent_script)
	var container := Node3D.new()
	container.name = "Container"
	var body_mesh := MeshInstance3D.new()
	body_mesh.mesh = BoxMesh.new()
	container.add_child(body_mesh)
	vehicle.add_child(container)
	main.add_child(vehicle)
	for i in 5: await process_frame
	vehicle.move = true
	for i in 3: await process_frame
	check(body_mesh.layers == TexelLayers.CHARACTERS, "child moved by its parent's script became a mover")

	# Physics bodies move without scripts.
	var crate := RigidBody3D.new()
	crate.freeze = true
	var crate_mesh := MeshInstance3D.new()
	crate_mesh.mesh = BoxMesh.new()
	crate.add_child(crate_mesh)
	main.add_child(crate)
	check(crate_mesh.layers == TexelLayers.CHARACTERS, "mesh under a RigidBody3D is a mover")
	# One mover rule everywhere: movers spawned later don't block the probe's sight rays, and their
	# skeletons are stepped, whatever made them movers.
	var enemy := CharacterBody3D.new()
	main.add_child(enemy)
	check(rig._char_rids.has(enemy.get_rid()) and rig._char_rids.has(crate.get_rid()), "late movers' bodies ignored by the probe sight rays")
	var enemy_rid := enemy.get_rid()
	enemy.queue_free()
	await process_frame
	check(not rig._char_rids.has(enemy_rid), "freed mover's body leaves the ignore list")
	var npc := Node3D.new()
	npc.add_to_group(&"texel_dynamic")
	var npc_skel := Skeleton3D.new()
	npc_skel.add_bone("root")
	npc.add_child(npc_skel)
	main.add_child(npc)
	check(main.get_node("TexelRenderer/AnimStepper")._rigs.has(npc_skel), "skeleton under a texel_dynamic node is stepped")

	# Alpha-blended movers (Kenney Platformer's clouds) must write character depth, or the composite
	# draws them over the world in front of them. The game's shared material stays as it was.
	var cloud_mat := StandardMaterial3D.new()
	cloud_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var cloud := Node3D.new()
	cloud.add_to_group(&"texel_dynamic")
	var cloud_mesh := MeshInstance3D.new()
	cloud_mesh.mesh = BoxMesh.new()
	cloud_mesh.set_surface_override_material(0, cloud_mat)
	cloud.add_child(cloud_mesh)
	main.add_child(cloud)
	var cm := cloud_mesh.get_active_material(0) as BaseMaterial3D
	check(cm.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS and cloud_mat.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA, "blended mover writes depth (pre-pass copy), game material untouched")
	# Same for a ShaderMaterial that blends; additive glows stay on top like particles.
	var blend_sh := Shader.new()
	blend_sh.code = "shader_type spatial;\n// render_mode unshaded;\nrender_mode cull_disabled;\nuniform float a = 0.5;\nvoid fragment() { ALBEDO = vec3(1.0); ALPHA = a; }\n"
	var add_sh := Shader.new()
	add_sh.code = "shader_type spatial;\nrender_mode blend_add;\nvoid fragment() { ALBEDO = vec3(1.0); ALPHA = 0.5; }\n"
	var blend_sm := ShaderMaterial.new()
	blend_sm.shader = blend_sh
	blend_sm.set_shader_parameter("a", 0.25)
	var add_sm := ShaderMaterial.new()
	add_sm.shader = add_sh
	var ghost := Node3D.new()
	ghost.add_to_group(&"texel_dynamic")
	var ghost_mesh := MeshInstance3D.new()
	ghost_mesh.mesh = BoxMesh.new()
	ghost_mesh.set_surface_override_material(0, blend_sm)
	var glow_mesh := MeshInstance3D.new()
	glow_mesh.mesh = BoxMesh.new()
	glow_mesh.material_override = add_sm
	ghost.add_child(ghost_mesh)
	ghost.add_child(glow_mesh)
	main.add_child(ghost)
	var gm2 := ghost_mesh.get_active_material(0) as ShaderMaterial
	check(gm2 != blend_sm and gm2.shader.code.contains("render_mode cull_disabled, depth_prepass_alpha;") and gm2.get_shader_parameter("a") == 0.25
		and blend_sm.shader == blend_sh, "blended ShaderMaterial mover writes depth (copy keeps its parameters), game material untouched")
	check(glow_mesh.material_override == add_sm, "additive ShaderMaterial mover left as is")

	# GridMap tiles get the matte pass too, on a copy of the library.
	var shiny := StandardMaterial3D.new()
	shiny.roughness = 0.1
	var tile := BoxMesh.new()
	var tile_mesh := ArrayMesh.new()
	tile_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, tile.get_mesh_arrays())
	tile_mesh.surface_set_material(0, shiny)
	var lib := MeshLibrary.new()
	lib.create_item(0)
	lib.set_item_mesh(0, tile_mesh)
	var gm := GridMap.new()
	gm.mesh_library = lib
	gm.set_cell_item(Vector3i(0, 0, 0), 0)
	main.add_child(gm)
	var gm_mat := gm.mesh_library.get_item_mesh(0).surface_get_material(0) as BaseMaterial3D
	check(gm.mesh_library != lib and gm_mat.specular_mode == BaseMaterial3D.SPECULAR_DISABLED, "GridMap tiles made matte")
	check(lib.get_item_mesh(0).surface_get_material(0) == shiny, "the game's MeshLibrary is untouched")
	print("CHECK ", "PASS" if fails.is_empty() else "FAIL %s" % [fails])
	quit()
