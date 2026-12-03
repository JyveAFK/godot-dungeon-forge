// Ambient particle field drawn as GL points: dust / embers / snow / wisps / spores.
// VERTEX = emitter position, UV.x = per-particle seed.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;

uniform float u_time = 0.0;
uniform float u_ramp = 1.0;
uniform float u_kind = 0.0;
uniform vec3 u_color : source_color = vec3(1.0);

varying float v_a;

float h(float n) { return fract(sin(n * 127.1) * 43758.5453); }

void vertex() {
	vec3 p = VERTEX;
	float s = UV.x, t, w;
	float tm = u_time;
	if (u_kind < 0.5) {            // dust motes in light shafts
		w = 0.05 + 0.05 * h(s + 3.1);
		p.x += sin(tm * 0.10 + s * 17.0) * 0.25;
		p.z += cos(tm * 0.08 + s * 23.0) * 0.25;
		p.y += 0.25 * sin(tm * 0.13 + s * 31.0);
		v_a = 0.10 + 0.08 * sin(tm * 0.5 + s * 40.0);
	} else if (u_kind < 1.5) {     // embers rising off lava + flames
		w = 0.045 + 0.05 * h(s + 3.1);
		t = fract(tm * (0.10 + 0.08 * h(s)) + s);
		p.y += t * (1.1 + 0.9 * h(s + 5.0));
		p.x += sin(t * 9.0 + s * 50.0) * 0.10;
		p.z += cos(t * 8.0 + s * 60.0) * 0.10;
		v_a = smoothstep(0.0, 0.05, t) * (1.0 - t) * (0.55 + 0.45 * sin(tm * 10.0 + s * 90.0));
	} else if (u_kind < 2.5) {     // snowfall
		w = 0.04 + 0.045 * h(s + 3.1);
		t = fract(tm * (0.035 + 0.02 * h(s)) + s);
		p.y += (1.0 - t) * 3.2;
		p.x += sin(tm * 0.5 + s * 30.0) * 0.3;
		p.z += cos(tm * 0.42 + s * 36.0) * 0.3;
		v_a = 0.5 * smoothstep(0.0, 0.05, t) * smoothstep(1.0, 0.95, t);
	} else if (u_kind < 3.5) {     // wisps hovering over graves/candles
		w = 0.09 + 0.07 * h(s + 3.1);
		p.x += sin(tm * 0.25 + s * 44.0) * 0.35;
		p.z += cos(tm * 0.21 + s * 52.0) * 0.35;
		p.y += 0.35 + 0.25 * sin(tm * 0.4 + s * 20.0);
		v_a = 0.16 + 0.14 * sin(tm * 1.3 + s * 70.0);
	} else {                       // spores drifting off moss/roots
		w = 0.035 + 0.04 * h(s + 3.1);
		t = fract(tm * 0.03 * (0.6 + h(s)) + s);
		p.y += t * 1.3 + 0.08;
		p.x += sin(tm * 0.35 + s * 25.0) * 0.3;
		p.z += cos(tm * 0.3 + s * 29.0) * 0.3;
		v_a = 0.35 * smoothstep(0.0, 0.08, t) * (1.0 - t);
	}
	v_a *= u_ramp;
	VERTEX = p;
	// w is a world-space width: convert to pixels at this depth, which works
	// for both orthographic (clip.w = 1) and perspective cameras
	vec4 clip = PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(p, 1.0));
	POINT_SIZE = max(w * VIEWPORT_SIZE.y * 0.5 * PROJECTION_MATRIX[1][1] / clip.w, 1.2);
}

void fragment() {
	float d = length(POINT_COORD - 0.5);
	float a = smoothstep(0.5, 0.12, d) * v_a;
	ALBEDO = u_color * (1.0 + 0.8 * smoothstep(0.3, 0.0, d));
	ALPHA = clamp(a, 0.0, 1.0);
}
