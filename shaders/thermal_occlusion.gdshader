shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, depth_test_disabled, cull_back;

uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;
uniform vec4 silhouette_color : source_color = vec4(1.0, 0.29, 0.04, 0.72);
uniform float depth_bias = 0.00008;

void fragment() {
	float scene_depth = textureLod(depth_texture, SCREEN_UV, 0.0).r;
	// Draw only when opaque level geometry is in front of this fragment.
	// SCREEN depth and transparent-pass FRAGCOORD use opposite comparison
	// directions in Forward+, despite the renderer's reversed-Z projection.
	if (scene_depth >= FRAGCOORD.z - depth_bias) {
		discard;
	}
	float pulse = 0.88 + 0.12 * sin(TIME * 4.0);
	ALBEDO = silhouette_color.rgb * pulse;
	ALPHA = silhouette_color.a;
}
