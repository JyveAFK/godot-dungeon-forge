// Ceilings: stone mapped triplanar in world space (the mesh is one piece), tinted
// by vertex colour. Ceilings face away from the sun and most torches, so a fake
// bounce from the lit floor keeps vaults and domes readable: strongest on faces
// pointing straight down, fading with height so tall domes darken toward the top.
shader_type spatial;
render_mode cull_back;

uniform sampler2D stone : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 bounce_color : source_color = vec3(1.0);
uniform float bounce = 1.1;

varying vec3 v_pos;
varying vec3 v_nrm;

void vertex() {
	v_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 b = pow(abs(v_nrm), vec3(4.0));
	b /= b.x + b.y + b.z;
	vec3 t = texture(stone, v_pos.zy).rgb * b.x + texture(stone, v_pos.xz).rgb * b.y
		+ texture(stone, v_pos.xy).rgb * b.z;
	vec3 albedo = t * COLOR.rgb;
	ALBEDO = albedo;
	ROUGHNESS = 0.92;
	METALLIC = 0.02;
	float down = clamp(-v_nrm.y, 0.0, 1.0);
	float fall = 1.0 / (1.0 + 0.08 * max(v_pos.y - 2.0, 0.0));
	// bounce_color only tints: its brightness is taken out
	vec3 tint = bounce_color / max(max(bounce_color.r, bounce_color.g), max(bounce_color.b, 0.001));
	EMISSION = albedo * tint * bounce * (0.3 + 0.7 * down) * fall;
}
