// Liquid surface: lava / ice / water / miasma (uMode 0..3).
// UV = corner-local coords (aE), COLOR = which sides border non-liquid (aM).
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;

uniform float u_time = 0.0;
uniform float u_mode = 0.0;
uniform float u_glow = 1.0;
uniform float u_op = 1.0;
uniform vec3 u_col_a : source_color = vec3(0.0);
uniform vec3 u_col_b : source_color = vec3(1.0);

varying vec2 v_p;

float h21(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
float vnoise(vec2 p) {
	vec2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
	float a = h21(i), b = h21(i + vec2(1, 0)), c = h21(i + vec2(0, 1)), d = h21(i + vec2(1, 1));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}
float fbm(vec2 p) {
	float v = 0.0, a = 0.5;
	for (int i = 0; i < 4; i++) { v += a * vnoise(p); p = p * 2.03 + 11.7; a *= 0.5; }
	return v;
}

void vertex() {
	v_p = VERTEX.xz;
}

void fragment() {
	vec2 vE = UV;
	vec4 vM = COLOR;
	vec3 col;
	float t = u_time;
	if (u_mode < 0.5) {
		float n = fbm(v_p * 0.55 + vec2(t * 0.045, t * 0.021));
		float crust = smoothstep(0.40, 0.62, n);
		float veins = smoothstep(0.06, 0.0, abs(n - 0.5));
		col = mix(u_col_b * 1.6, u_col_a, crust);
		col += vec3(1.0, 0.72, 0.32) * veins * 0.9;
		col += u_col_b * 0.22 * (0.5 + 0.5 * sin(t * 1.7 + n * 22.0));
	} else if (u_mode < 1.5) {
		float n = fbm(v_p * 0.8);
		float cr = smoothstep(0.47, 0.5, abs(fract(n * 6.0) - 0.5));
		col = mix(u_col_a, u_col_b, n);
		col += vec3(1.0) * cr * 0.16;
		float tw = step(0.994, h21(floor(v_p * 3.0) + floor(t * 2.0)));
		col += vec3(0.8, 0.95, 1.0) * tw * 0.45;
	} else if (u_mode < 2.5) {
		float n = fbm(v_p * 0.7 + vec2(t * 0.05, -t * 0.035));
		float n2 = fbm(v_p * 1.3 - vec2(t * 0.04, t * 0.05));
		float caust = pow(1.0 - abs(n - n2), 6.0);
		col = mix(u_col_a, u_col_b, n * 0.85) + vec3(0.5, 0.9, 0.8) * caust * 0.35;
	} else {
		vec2 w = v_p + 1.5 * vec2(fbm(v_p * 0.35 + t * 0.02), fbm(v_p * 0.35 - t * 0.016));
		float n = fbm(w * 0.5);
		col = mix(u_col_a, u_col_b, smoothstep(0.25, 0.75, n));
		col += u_col_b * 0.3 * smoothstep(0.6, 0.9, n);
	}
	// soften true borders only
	float e = 0.0;
	e = max(e, vM.x * smoothstep(0.26, 0.5, -vE.x));
	e = max(e, vM.y * smoothstep(0.26, 0.5, vE.x));
	e = max(e, vM.z * smoothstep(0.26, 0.5, -vE.y));
	e = max(e, vM.w * smoothstep(0.26, 0.5, vE.y));
	float a_out = u_op;
	if (u_mode < 0.5) col = mix(col, vec3(0.10, 0.03, 0.01), e * 0.85);
	else if (u_mode < 1.5) col *= (1.0 - 0.25 * e);
	else if (u_mode < 2.5) col *= (1.0 - 0.4 * e);
	else a_out *= (1.0 - 0.55 * e);
	ALBEDO = col * (0.5 + u_glow);
	ALPHA = a_out;
}
