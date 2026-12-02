// Screen-space finishing pass: tilt-shift focus band, cool-shadow / warm-highlight
// grade, saturation + contrast, vignette and film grain. Bloom comes from the
// WorldEnvironment glow; tone mapping from the Environment (ACES).
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float tilt = 1.0;
uniform float time = 0.0;

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 px = SCREEN_PIXEL_SIZE;
	vec3 col = texture(screen_tex, uv).rgb;
	float band = smoothstep(0.15, 0.52, abs(uv.y - 0.5)) * tilt;
	float r = band * 3.4;
	vec3 b = col * 0.4;
	b += texture(screen_tex, uv + vec2( px.x * r,  px.y * r * 0.6)).rgb * 0.15;
	b += texture(screen_tex, uv + vec2(-px.x * r,  px.y * r * 0.6)).rgb * 0.15;
	b += texture(screen_tex, uv + vec2( px.x * r, -px.y * r * 0.6)).rgb * 0.15;
	b += texture(screen_tex, uv + vec2(-px.x * r, -px.y * r * 0.6)).rgb * 0.15;
	col = mix(col, b, min(1.0, band));
	float lum = dot(col, vec3(0.299, 0.587, 0.114));
	col = mix(col, col * vec3(0.90, 0.97, 1.12), (1.0 - smoothstep(0.0, 0.4, lum)) * 0.38);
	col = mix(col, col * vec3(1.07, 1.01, 0.93), smoothstep(0.45, 1.0, lum) * 0.28);
	col = mix(vec3(lum), col, 1.09);
	col = (col - 0.5) * 1.05 + 0.5;
	float vg = smoothstep(1.35, 0.5, length(uv - 0.5) * 1.55);
	col *= mix(0.78, 1.02, vg);
	float gr = fract(sin(dot(FRAGCOORD.xy + mod(time, 10.0) * 37.0, vec2(12.9898, 78.233))) * 43758.5453);
	col += (gr - 0.5) * 0.02;
	COLOR = vec4(max(col, 0.0), 1.0);
}
