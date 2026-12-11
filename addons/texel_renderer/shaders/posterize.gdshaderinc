// OKLab lightness posterize + 4x4 Bayer dither + optional palette snap.
// Shared by pixel_v1/posterize.gdshader (per screen pixel) and texel_splat.gdshader (per cube texel).

uniform int bands = 6;
uniform float dither_strength = 1.0;
uniform bool use_palette = false;
uniform sampler2D palette : filter_nearest;

const float BAYER[16] = float[](0.0, 8.0, 2.0, 10.0, 12.0, 4.0, 14.0, 6.0, 3.0, 11.0, 1.0, 9.0, 15.0, 7.0, 13.0, 5.0);

vec3 to_linear(vec3 c) { return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c)); }
vec3 to_srgb(vec3 c) { return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(0.0031308, c)); }

vec3 oklab(vec3 c) {
	vec3 lms = mat3(vec3(0.4122214708, 0.2119034982, 0.0883024619),
			vec3(0.5363325363, 0.6806995451, 0.2817188376),
			vec3(0.0514459929, 0.1073969566, 0.6299787005)) * c;
	lms = sign(lms) * pow(abs(lms), vec3(1.0 / 3.0));
	return mat3(vec3(0.2104542553, 1.9779984951, 0.0259040371),
			vec3(0.7936177850, -2.4285922050, 0.7827717662),
			vec3(-0.0040720468, 0.4505937099, -0.8086757660)) * lms;
}

vec3 oklab_to_linear(vec3 c) {
	vec3 lms = mat3(vec3(1.0, 1.0, 1.0),
			vec3(0.3963377774, -0.1055613458, -0.0894841775),
			vec3(0.2158037573, -0.0638541728, -1.2914855480)) * c;
	lms = lms * lms * lms;
	return mat3(vec3(4.0767416621, -1.2684380046, -0.0041960863),
			vec3(-3.3077115913, 2.6097574011, -0.7034186147),
			vec3(0.2309699292, -0.3413193965, 1.7076147010)) * lms;
}

// Fog by distance from the camera (probe_rig.gd fog / fog_color): the probe captures have none,
// since a capture fogs by distance from its probe. lin: linear colour. Sky: fog at fog.y, times fog.z.
// px: screen pixel. The fog changes a wall by only a few 8-bit steps, so the screen's rounding drew
// a ring around the camera at each step (it looked like a light following the player): an ordered
// dither of one step hides them.
uniform vec3 fog_color = vec3(0.0);   // linear
uniform vec3 fog = vec3(0.0);         // density (0 = off), length (m), sky amount
vec3 apply_fog(vec3 lin, float dist, bool sky, ivec2 px) {
	if (fog.x <= 0.0) return lin;
	float a = 1.0 - exp(-fog.x * min(dist, fog.y));
	vec3 s = to_srgb(mix(lin, fog_color, sky ? a * fog.z : a));
	s += ((BAYER[(px.y % 4) * 4 + (px.x % 4)] + 0.5) / 16.0 - 0.5) / 255.0;
	return to_linear(max(s, vec3(0.0)));
}

// Nearest palette colour (OKLab distance) to lin (linear) whose OKLab is lab, when use_palette.
vec3 palette_snap(vec3 lin, vec3 lab) {
	if (!use_palette) return lin;
	int count = min(textureSize(palette, 0).x, 64);
	float best = 1e9;
	vec3 pick = lin;
	for (int i = 0; i < count; i++) {
		vec3 c = to_linear(texelFetch(palette, ivec2(i, 0), 0).rgb);
		float dist = distance(oklab(c), lab);
		if (dist < best) { best = dist; pick = c; }
	}
	return pick;
}

// Ordered dither offset in [-0.5, 0.5) for pixel/texel p.
float bayer(ivec2 p) { return (BAYER[(p.y % 4) * 4 + (p.x % 4)] + 0.5) / 16.0 - 0.5; }

// srgb: tonemapped colour, sRGB-encoded. p: the pixel/texel the dither is anchored to. Returns linear.
// ds: dither strength (texel_splat fades it with distance).
vec3 posterize_ds(vec3 srgb, ivec2 p, float ds) {
	vec3 lab = oklab(to_linear(srgb));
	float n = float(bands);
	float l = floor(lab.x * n + bayer(p) * ds + 0.5) / n;
	lab.yz *= l > 0.0 ? 1.0 : 0.0;
	lab.x = l;
	return palette_snap(max(oklab_to_linear(lab), vec3(0.0)), lab);
}

vec3 posterize(vec3 srgb, ivec2 p) { return posterize_ds(srgb, p, dither_strength); }
