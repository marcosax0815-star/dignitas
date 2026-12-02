shader_type canvas_item;

// Animierter Weltraum-Hintergrund, komplett prozedural (kein Textur-Asset noetig) -
// funkelnde Sterne und gelegentliche Sternschnuppen vor dunklem Grund.

uniform vec2 resolution = vec2(1600.0, 900.0);
uniform vec4 void_color : source_color = vec4(0.03, 0.01, 0.05, 1.0);
// Winkel und Breite des Milchstrassenbandes (Blick von innen auf den Nachthimmel, nicht
// von aussen auf die Galaxie).
uniform float milkyway_angle = 0.34;
uniform float milkyway_width = 230.0;

// "Hash without Sine" (Dave Hoskins) - deutlich bessere Streuung als eine einfache
// fract(sin(...))-Variante, dadurch keine sichtbaren sich wiederholenden Linien/Muster
// im Sternenraster.
float hash(vec2 p) {
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// Einfaches Werte-Rauschen (bilinear interpoliert) als Basis fuer die wolkige Struktur
// des Milchstrassenbandes.
float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash(i);
	float b = hash(i + vec2(1.0, 0.0));
	float c = hash(i + vec2(0.0, 1.0));
	float d = hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

// Mehrere Rauschschichten uebereinander (fractal brownian motion) fuer eine organische,
// wolkenartige statt gleichmaessig-flache Struktur.
float fbm(vec2 p) {
	float total = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 4; i++) {
		total += noise(p) * amp;
		p *= 2.0;
		amp *= 0.5;
	}
	return total;
}

void fragment() {
	vec2 px = UV * resolution;
	vec3 col = void_color.rgb;

	// Milchstrassenband: ein breiter, weicher diagonaler Streifen quer durchs Bild, mit
	// wolkiger Dichte-Variation und einem leichten Farbwechsel zwischen warmem Weiss und
	// kuehlem Blau - wie der echte Nachthimmel-Anblick von der Erde aus.
	vec2 band_dir = vec2(cos(milkyway_angle), sin(milkyway_angle));
	vec2 band_normal = vec2(-band_dir.y, band_dir.x);
	vec2 center_screen = resolution * 0.5;
	float perp = dot(px - center_screen, band_normal);
	float warp = (fbm(px * 0.004 + vec2(0.0, TIME * 0.003)) - 0.5) * 160.0;
	float band_dist = abs(perp + warp);
	float band_falloff = band_dist / milkyway_width;
	float band_mask = exp(-band_falloff * band_falloff);
	float cloud = fbm(px * 0.008 + band_dir * 3.0);
	float band_density = band_mask * (0.35 + 0.65 * cloud);

	vec3 warm_haze = vec3(0.78, 0.72, 0.66);
	vec3 cool_blue = vec3(0.45, 0.58, 0.9);
	vec3 milkyway_color = mix(warm_haze, cool_blue, fbm(px * 0.012 + 50.0));
	col += milkyway_color * band_density * 0.45;

	// Sterne, ueber das ganze Bild verteilt - innerhalb des Milchstrassenbandes deutlich
	// dichter (wie im echten Nachthimmel). Alle sind durchgehend sichtbar (Mindesthelligkeit),
	// faeden aber individuell phasen- und tempoversetzt rein/raus statt hart an/aus zu blinken.
	vec2 star_cell = floor(px / 3.0);
	float star_threshold = mix(0.996, 0.975, band_density);
	float star = step(star_threshold, hash(star_cell));
	float phase = hash(star_cell + 7.0) * TAU;
	float fade_speed = 0.15 + 0.35 * hash(star_cell + 13.0);
	float breathe = 0.5 + 0.5 * sin(TIME * fade_speed + phase);
	float brightness = mix(0.12, 1.0, breathe);
	col += vec3(star * brightness);

	// Sternschnuppe: alle paar Sekunden ein kleiner, schnell fliegender Lichtpunkt mit
	// verblassender Spur. Start, Richtung und Tempo werden pro Zyklus per Hash "zufaellig"
	// neu gewuerfelt, damit nicht jede Sternschnuppe identisch aussieht.
	float meteor_period = 4.5;
	float meteor_duration = 1.1;
	float cycle = floor(TIME / meteor_period);
	float cycle_time = mod(TIME, meteor_period);

	float go_right = step(0.5, hash(vec2(cycle, 3.1)));
	vec2 meteor_dir = normalize(vec2(mix(-1.0, 1.0, go_right), 0.55));
	vec2 meteor_start = vec2(hash(vec2(cycle, 4.2)) * resolution.x, hash(vec2(cycle, 5.3)) * resolution.y * 0.4);
	float meteor_speed = mix(450.0, 800.0, hash(vec2(cycle, 6.4)));
	vec2 meteor_pos = meteor_start + meteor_dir * meteor_speed * cycle_time;

	vec2 rel = px - meteor_pos;
	float head_dist = length(rel);
	float along = dot(rel, meteor_dir);
	float trail_length = 55.0;
	float behind = clamp(-along / trail_length, 0.0, 1.0);
	vec2 perp_vec = rel - meteor_dir * along;
	float perp_dist = length(perp_vec);

	float head_glow = smoothstep(2.5, 0.0, head_dist);
	float trail_mask = step(0.0, -along) * step(-along, trail_length);
	float trail_glow = trail_mask * (1.0 - behind) * smoothstep(1.2, 0.0, perp_dist);
	float meteor_glow = max(head_glow, trail_glow * 0.8);

	float fade_in = smoothstep(0.0, 0.15, cycle_time);
	float fade_out = 1.0 - smoothstep(meteor_duration - 0.25, meteor_duration, cycle_time);
	meteor_glow *= fade_in * fade_out;

	col += vec3(1.0, 1.0, 0.95) * meteor_glow;

	COLOR = vec4(col, 1.0);
}
