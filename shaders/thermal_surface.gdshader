shader_type spatial;
render_mode unshaded, cull_back, depth_draw_opaque;

// Cold geometry as a thermal sensor sees it.
//
// Nothing structural in the facility radiates, so the whole shell sits a hair
// above black. That leaves the sensor with almost no signal to draw walls with,
// which is the entire point of the look: the world is barely there and living
// things are unmissable. Three cheap terms put back exactly enough structure to
// play against, and no more.
//
//   top     upward faces read brightest, because the camera is nearly overhead
//           and a cover block is mostly its own lid from up there
//   rim     a slight lift on faces turned away from the viewer
//   grid    a faint calibration lattice, so distance is still judgeable
//
// The rim term is kept small on purpose. N dot V is not an edge detector: it
// measures how obliquely a surface is being viewed, so on a tall wall seen from
// a near-overhead camera it is near its maximum across the entire face and
// lights the whole thing up. The readable edges come from real outline geometry
// the room builder places along the tops of blocks instead.
//
// Everything is driven from world position and normals, so no geometry here
// needs UVs or textures, exactly as before.

uniform vec3 cold_color : source_color = vec3(0.020, 0.035, 0.060);
uniform vec3 sensor_color : source_color = vec3(0.30, 0.52, 0.78);

uniform float top_gain : hint_range(0.0, 2.0) = 0.30;
uniform float rim_gain : hint_range(0.0, 4.0) = 1.30;
uniform float rim_sharpness : hint_range(0.5, 8.0) = 2.60;

// The calibration lattice. Kept far dimmer than the old grid look: it is a
// depth cue, not the subject.
uniform float grid_size = 2.0;
uniform float grid_width : hint_range(0.002, 0.2) = 0.012;
uniform float grid_gain : hint_range(0.0, 1.0) = 0.10;

// A single band travelling along Z, the way a scanning sensor refreshes. Slow
// and faint on purpose; it is there to keep a still frame alive, not to read as
// a moving stripe.
uniform float sweep_period = 9.0;
uniform float sweep_thickness = 2.2;
uniform float sweep_gain : hint_range(0.0, 1.0) = 0.16;
uniform float sweep_span = 40.0;

varying vec3 world_pos;
varying vec3 world_normal;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

// Anti-aliased lattice coverage for one plane of a triplanar projection.
float lattice(vec2 uv) {
	vec2 g = uv / grid_size;
	vec2 d = abs(fract(g + 0.5) - 0.5);
	vec2 aa = fwidth(g);
	vec2 lines = 1.0 - smoothstep(vec2(grid_width) - aa, vec2(grid_width) + aa, d);
	return max(lines.x, lines.y);
}

void fragment() {
	vec3 n = abs(normalize(world_normal));
	// Sharpen the blend so faces pick one projection instead of smearing three.
	n = pow(n, vec3(8.0));
	n /= max(n.x + n.y + n.z, 0.0001);

	float grid = lattice(world_pos.zy) * n.x
		+ lattice(world_pos.xz) * n.y
		+ lattice(world_pos.xy) * n.z;

	// In view space the direction to the camera is +Z, so this is N dot V.
	float facing = clamp(dot(normalize(NORMAL), vec3(0.0, 0.0, 1.0)), 0.0, 1.0);
	float rim = pow(1.0 - facing, rim_sharpness);
	float up = clamp(world_normal.y, 0.0, 1.0);

	// TIME is seconds; wrapping it by the period keeps the band travelling the
	// same span forever without the float growing without bound.
	float sweep_z = (fract(TIME / sweep_period) - 0.5) * sweep_span;
	float sweep = exp(-pow((world_pos.z - sweep_z) / sweep_thickness, 2.0));

	vec3 c = cold_color;
	c += sensor_color * top_gain * up;
	c += sensor_color * rim_gain * rim;
	c += sensor_color * grid_gain * grid;
	c += sensor_color * sweep_gain * sweep * (0.35 + 0.65 * up);

	ALBEDO = c;
	ALPHA = 1.0;
}
