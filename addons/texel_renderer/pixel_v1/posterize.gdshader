shader_type canvas_item;
// Runs on the upscaled low-res image (after tonemap + glow). Dither is screen-anchored here,
// so it crawls when the camera moves; the Splat render mode anchors it to cube texels instead.
#include "res://addons/texel_renderer/shaders/posterize.gdshaderinc"

void fragment() {
	ivec2 p = ivec2(floor(UV * vec2(textureSize(TEXTURE, 0))));   // low-res pixel
	COLOR = vec4(to_srgb(posterize(texture(TEXTURE, UV).rgb, p)), 1.0);
}
