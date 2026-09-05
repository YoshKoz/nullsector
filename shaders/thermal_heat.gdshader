shader_type spatial;
render_mode unshaded, cull_back, depth_draw_opaque;

// Anything that radiates: bodies, and the machinery still under power.
//
// The whole readability model of this look lives here. The chamber is cold and
// nearly black, so a heat source is the only bright thing on screen and the eye
// goes straight to it. Temperature then carries the game state that colour used
// to carry arbitrarily -- a calm guard is merely warm, a hunting one is glowing
// -- which means threat is legible at a glance without a HUD element for it.

// 0 is ambient and 1 is the top of the scale. Driven from code.
uniform float heat : hint_range(0.0, 1.0) = 0.8;
// Edges of a body present less depth to a sensor, so they read cooler. This is
// what stops an actor looking like a flat sticker and gives it volume without
// a single light in the scene.
uniform float edge_cooling : hint_range(0.0, 1.0) = 0.30;
// Pushed above 1.0 so the HDR glow pass picks hot bodies up as bloom.
uniform float radiance : hint_range(0.0, 4.0) = 1.35;

varying vec3 world_normal;

void vertex() {
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

// Ironbow: the standard thermographic ramp, black through purple and red into
// orange, yellow and finally white-hot. Using the real palette rather than an
// invented one is what makes the image read as a sensor at a glance.
vec3 ironbow(float t) {
	t = clamp(t, 0.0, 1.0);
	// Weighted so the violet end stays narrow. An even spread puts half the
	// usable range in magenta, which reads as neither cold nor hot and makes
	// every warm object in frame look the same as every other.
	vec3 c = vec3(0.03, 0.010, 0.06);
	c = mix(c, vec3(0.20, 0.03, 0.22), smoothstep(0.00, 0.18, t));
	c = mix(c, vec3(0.55, 0.05, 0.18), smoothstep(0.18, 0.38, t));
	c = mix(c, vec3(0.90, 0.16, 0.06), smoothstep(0.38, 0.56, t));
	c = mix(c, vec3(1.00, 0.45, 0.04), smoothstep(0.56, 0.72, t));
	c = mix(c, vec3(1.00, 0.78, 0.15), smoothstep(0.72, 0.86, t));
	c = mix(c, vec3(1.00, 0.98, 0.92), smoothstep(0.86, 1.00, t));
	return c;
}

void fragment() {
	// In view space the direction to the camera is +Z, so this is N dot V.
	float facing = clamp(dot(normalize(NORMAL), vec3(0.0, 0.0, 1.0)), 0.0, 1.0);
	float rim = pow(1.0 - facing, 2.0);

	// Upward faces are what the overhead camera actually sees, so they hold the
	// full temperature; the falloff is kept off them.
	float up = clamp(world_normal.y, 0.0, 1.0);
	float t = heat - rim * edge_cooling * (1.0 - up * 0.7);

	ALBEDO = ironbow(t) * radiance;
	ALPHA = 1.0;
}
