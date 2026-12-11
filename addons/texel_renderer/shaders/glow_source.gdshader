// glow_source.gdshader: HDR light added on top of a flame, drawn only in the Splat main view
// (TexelLayers.GLOW, pixel_v1.gd). Splat pixels stay <= 1, so with the view's glow threshold at 1 only
// these spots bloom, in screen space, around the real flame. Probes never see it, so no halo gets
// baked onto walls. Depth-tested against the splats: a pillar in front hides it.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_back, shadows_disabled, fog_disabled;

uniform vec3 color : source_color = vec3(1.0, 0.54, 0.24);
uniform float energy = 2.0;
uniform float pull = 0.15;   // metres toward the camera: beats its own flame splat, not a pillar in front

void vertex() {
	// Along the view ray, so the screen position doesn't change.
	vec3 vp = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vp += normalize(-vp) * pull;
	POSITION = PROJECTION_MATRIX * vec4(vp, 1.0);
}

void fragment() {
	ALBEDO = color * energy;
}
