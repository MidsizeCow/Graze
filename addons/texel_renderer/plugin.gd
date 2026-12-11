@tool
extends EditorPlugin
# Registers the settings-file project setting and raises the D3D12
# descriptor heaps the probes need (36 viewports run the defaults out in long sessions).
# It never forces a rendering driver. Disabling leaves the game's settings as they are.

const MIN_SETTINGS := {
	"rendering/rendering_device/d3d12/max_resource_descriptors": 1000000,
	"rendering/rendering_device/d3d12/max_sampler_descriptors": 2048,
}

# Every editor start too, not just the Enable click: a project can arrive with the plugin already on.
func _enter_tree() -> void:
	var dirty := false
	if not ProjectSettings.has_setting(RenderSettings.PROJECT_SETTING):
		ProjectSettings.set_setting(RenderSettings.PROJECT_SETTING, RenderSettings.DEFAULT_PATH)
		dirty = true
	ProjectSettings.set_initial_value(RenderSettings.PROJECT_SETTING, RenderSettings.DEFAULT_PATH)
	ProjectSettings.add_property_info({name = RenderSettings.PROJECT_SETTING, type = TYPE_STRING,
		hint = PROPERTY_HINT_FILE, hint_string = "*.tres"})
	for k in MIN_SETTINGS:
		if int(ProjectSettings.get_setting(k, 0)) < MIN_SETTINGS[k]:
			ProjectSettings.set_setting(k, MIN_SETTINGS[k])
			dirty = true
	if dirty:
		ProjectSettings.save()
