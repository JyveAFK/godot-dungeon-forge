// Additive textured decal / sprite: cracks, rune ring, portal swirl, light shafts, glow skirts.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;

uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_disable;
uniform vec3 tint : source_color = vec3(1.0);
uniform float opacity = 1.0;
uniform float use_instance_color = 1.0; // 1 for MultiMesh sets, 0 for single meshes

void fragment() {
	vec4 t = texture(tex, UV);
	vec3 c = mix(vec3(1.0), COLOR.rgb, use_instance_color) * tint;
	ALBEDO = t.rgb * c;
	ALPHA = t.a * opacity;
}
