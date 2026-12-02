// Emissive "glow" material for flames, crystals, runes on props (instance colour).
shader_type spatial;
render_mode unshaded, cull_back, shadows_disabled;

uniform float boost = 1.6; // pushes colours past the glow threshold for bloom

void fragment() {
	ALBEDO = COLOR.rgb * boost;
}
