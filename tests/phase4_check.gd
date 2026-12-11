extends SceneTree
# Phase 4 self-check: PixelV1 pipeline wired, settings read live, world materials made matte.
# Run: <godot_console.exe> --headless --path . --script res://tests/phase4_check.gd   (prints CHECK PASS/FAIL)

var S: RenderSettings   # the instance the render scripts use (set after main loads)
var fails := []

func check(ok: bool, what: String) -> void:
	print("CHECK ", "ok   " if ok else "FAIL ", what)
	if not ok:
		fails.append(what)

func _initialize() -> void:
	var main = load("res://demo/main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	await process_frame   # TexelRenderer builds the render nodes in _ready
	S = main.get_node("TexelRenderer/PixelV1").S
	S.render_mode = RenderSettings.RenderMode.PIXEL_V1   # this check covers the v1 pipeline (Phase 6 made Splat the default)
	for i in 10: await process_frame
	var arena: Node3D = main.get_node("Arena")
	var px = main.get_node("TexelRenderer/PixelV1")
	var sub: SubViewport = px.get_node("SubViewport")
	var cam: Camera3D = sub.get_node("Camera3D")
	var main_cam: Camera3D = main.get_node("FreeCam")

	check(root.disable_3d, "root viewport 3D off")
	check(root.get_camera_3d() == main_cam, "main camera still current in root")
	check(sub.size == S.internal_resolution, "subviewport at internal res %s" % sub.size)
	check(sub.find_world_3d() == arena.get_world_3d(), "subviewport shares the world")
	check(cam.global_transform.is_equal_approx(main_cam.global_transform), "proxy camera follows main camera")

	var old_res := S.internal_resolution
	S.internal_resolution = Vector2i(480, 270)
	S.brazier_energy = 7.0; S.flicker_amount = 0.0
	await process_frame
	await process_frame
	check(sub.size == Vector2i(480, 270), "internal res change applied live")
	var lights := get_nodes_in_group("brazier")
	check(lights.size() >= 6 and lights.all(func(l): return l.shadow_enabled), "%d braziers with shadows" % lights.size())
	check(is_equal_approx(lights[0].light_energy, 7.0), "brazier energy applied live (%.2f)" % lights[0].light_energy)
	check(lights[0].get_node_or_null("Flame") is MeshInstance3D, "flame mesh")
	S.internal_resolution = old_res

	var floor_mi: MeshInstance3D = arena.get_node("World/Floor")
	var m := floor_mi.get_active_material(0) as BaseMaterial3D
	check(m and m.specular_mode == BaseMaterial3D.SPECULAR_DISABLED and m.roughness == 1.0 and m.diffuse_mode == BaseMaterial3D.DIFFUSE_LAMBERT, "world material matte, Lambert")
	S.world_specular = true
	await process_frame
	check(m.specular_mode != BaseMaterial3D.SPECULAR_DISABLED and m.roughness == 1.0, "World Specular on: shine back")
	S.world_specular = false
	await process_frame
	check(m.specular_mode == BaseMaterial3D.SPECULAR_DISABLED and m.diffuse_mode == BaseMaterial3D.DIFFUSE_LAMBERT, "World Specular off again: matte")

	print("CHECK PASS" if fails.is_empty() else "CHECK FAIL " + str(fails))
	quit(0 if fails.is_empty() else 1)
