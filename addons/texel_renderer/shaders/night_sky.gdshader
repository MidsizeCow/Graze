shader_type sky;
// Night sky: dark gradient, pixel stars, big moon at the first directional light (the Moon node).

uniform vec3 top_color : source_color = vec3(0.01, 0.01, 0.04);
uniform vec3 horizon_color : source_color = vec3(0.07, 0.05, 0.14);
uniform float star_density = 0.012;
uniform float moon_size = 6.0;           // degrees (radius)
uniform vec3 moon_tint : source_color = vec3(0.85, 0.9, 1.0);
uniform float star_cells = 900.0;        // cells around the horizon, ~1 low-res pixel each

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void sky() {
	vec3 d = EYEDIR;
	float up = clamp(d.y, 0.0, 1.0);
	vec3 col = mix(horizon_color, top_color, sqrt(up));
	if (d.y < 0.0) {
		col = horizon_color * 0.4;   // below the horizon: walls hide it anyway
	}

	// Stars: quantize direction into cells (longitude x latitude), one star per lucky cell.
	if (!AT_CUBEMAP_PASS && d.y > 0.0) {
		vec2 sph = vec2(atan(d.x, d.z) / 6.2831853, asin(d.y) / 6.2831853);
		vec2 cell = floor(sph * star_cells);
		float h = hash(cell);
		if (h < star_density) {
			float b = hash(cell + 17.0);
			col += vec3(0.6 + 0.4 * b) * smoothstep(0.05, 0.3, d.y) * (0.5 + b);
		}
	}

	// Moon: disc with a soft halo and a few darker "seas".
	if (LIGHT0_ENABLED) {
		vec3 md = normalize(LIGHT0_DIRECTION);
		float ang = acos(clamp(dot(d, md), -1.0, 1.0));
		float r = radians(moon_size);
		col += moon_tint * 0.08 * exp(-ang / r * 1.5);   // halo
		if (ang < r) {
			vec3 t = normalize(cross(md, vec3(0.0, 1.0, 0.0)));
			vec3 b = cross(t, md);
			vec2 q = vec2(dot(d, t), dot(d, b)) / sin(r);   // -1..1 across the disc
			float sea = smoothstep(0.35, 0.3, length(q - vec2(0.25, 0.2)))
					+ smoothstep(0.25, 0.2, length(q - vec2(-0.3, -0.25)));
			col = moon_tint * (1.6 - 0.5 * clamp(sea, 0.0, 1.0));
		}
	}
	COLOR = col;
}
