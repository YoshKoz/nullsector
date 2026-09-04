shader_type spatial;
render_mode unshaded, cull_back, depth_draw_opaque;

// Triplanar world-space grid. Because the pattern is generated from world
// coordinates, geometry needs no UVs and no textures at all -- a box scaled to
// any size gets a correctly-proportioned grid for free. That is the whole
// reason the VR-simulation aesthetic costs almost nothing to produce.

uniform vec3 base_color : source_color = vec3(0.015, 0.03, 0.05);
uniform vec3 line_color : source_color = vec3(0.15, 0.85, 1.0);
// Metres per grid cell.
uniform float grid_size = 1.0;
// Line thickness as a fraction of a cell.
uniform float line_width : hint_range(0.002, 0.25) = 0.02;
// Pushed above 1.0 so the HDR glow pass picks the lines up as bloom.
uniform float line_energy : hint_range(0.0, 8.0) = 2.2;
// Every tenth line is brighter, which gives the eye a sense of scale.
uniform float major_every = 5.0;
uniform float major_boost : hint_range(1.0, 4.0) = 2.0;

varying vec3 world_pos;
varying vec3 world_normal;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

// Returns line coverage in 0..1 for one plane of the triplanar projection.
// fwidth() keeps the lines a constant width on screen instead of aliasing to
// noise in the distance.
float grid_plane(vec2 uv, float cell, float width, out float major) {
	vec2 g = uv / cell;
	vec2 d = abs(fract(g + 0.5) - 0.5);
	vec2 aa = fwidth(g);
	vec2 lines = 1.0 - smoothstep(vec2(width) - aa, vec2(width) + aa, d);
	float minor = max(lines.x, lines.y);

	// Same test again at the major spacing.
	vec2 gm = g / major_every;
	vec2 dm = abs(fract(gm + 0.5) - 0.5);
	vec2 aam = fwidth(gm);
	vec2 linesm = 1.0 - smoothstep(vec2(width) - aam, vec2(width) + aam, dm);
	major = max(linesm.x, linesm.y);

	return minor;
}

void fragment() {
	vec3 n = abs(normalize(world_normal));
	// Sharpen the blend so faces pick one projection instead of smearing three.
	n = pow(n, vec3(8.0));
	n /= max(n.x + n.y + n.z, 0.0001);

	float mx;
	float my;
	float mz;
	float minor =
		  grid_plane(world_pos.zy, grid_size, line_width, mx) * n.x
		+ grid_plane(world_pos.xz, grid_size, line_width, my) * n.y
		+ grid_plane(world_pos.xy, grid_size, line_width, mz) * n.z;
	float major = mx * n.x + my * n.y + mz * n.z;

	float intensity = minor * line_energy + major * line_energy * (major_boost - 1.0);
	ALBEDO = base_color + line_color * intensity;
	ALPHA = 1.0;
}
