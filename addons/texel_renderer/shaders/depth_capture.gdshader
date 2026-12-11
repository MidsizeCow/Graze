// depth_capture.gdshader (Forward+, reverse Z)
// Fullscreen quad that writes LINEAR depth / max_dist into a probe face's depth SubViewport.
// Set up by render/splat/probe_rig.gd: QuadMesh 2x2, visual layer 3 (only the depth probe
// cameras see it), depth SubViewport use_hdr_2d = true + a plain Environment (linear tonemap,
// no glow/fog) so the value comes out unchanged.

shader_type spatial;
render_mode unshaded, fog_disabled, depth_draw_never, depth_test_disabled, shadows_disabled, cull_disabled;

uniform sampler2D depth_texture : hint_depth_texture, filter_nearest;
uniform float max_dist = 100.0;

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);   // cover the whole screen
}

void fragment() {
	float raw = texture(depth_texture, SCREEN_UV).r;
	vec4 view = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, raw, 1.0);
	float linear_depth = -view.z / view.w;   // raw 0 (nothing drawn) -> infinity -> 1
	ALBEDO = vec3(clamp(linear_depth / max_dist, 0.0, 1.0));
}
