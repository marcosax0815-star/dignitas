shader_type canvas_item;

// Dunkler Hintergrund mit feinem Punktraster (Look wie die Railway-Projektansicht).
// Die Punkte liegen fest in der Spielwelt (bewegen sich mit der Kamera), sind aber immer
// gleich gross auf dem Bildschirm (Groesse in Bildschirm-Pixeln, egal wie weit herausgezoomt).
uniform vec4 bg_color : source_color = vec4(0.0745, 0.0667, 0.1098, 1.0);
uniform vec4 dot_color : source_color = vec4(0.161, 0.157, 0.204, 1.0);
uniform float spacing = 36.0;
uniform float dot_radius_px = 1.3;

varying vec2 world_pos;

void vertex() {
	world_pos = VERTEX;
}

void fragment() {
	float px = max(fwidth(world_pos.x), 0.0001);
	vec2 cell = mod(world_pos, spacing) - vec2(spacing * 0.5);
	float d = length(cell);
	float r = dot_radius_px * px;
	float a = 1.0 - smoothstep(r - px * 0.6, r + px * 0.6, d);
	COLOR = mix(bg_color, dot_color, a);
}
