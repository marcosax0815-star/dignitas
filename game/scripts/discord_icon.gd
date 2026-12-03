extends Control

## Kleines eigenes Chat-Symbol (Sprechblase mit drei Punkten) fuer den Discord-Button im
## Hauptmenue - bewusst selbst gezeichnet statt des Discord-Logos.

@export var color: Color = Color(1, 1, 1, 0.95)
@export var dot_color: Color = Color(0.04, 0.05, 0.08, 1)

func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	var body_h: float = h * 0.78
	var r: float = body_h * 0.35
	var body := Rect2(Vector2.ZERO, Vector2(w, body_h))
	# Abgerundete Sprechblase (Rechteck + Kreise an den Ecken) und kleiner Zipfel unten links.
	draw_rect(Rect2(Vector2(r, 0), Vector2(w - 2.0 * r, body_h)), color)
	draw_rect(Rect2(Vector2(0, r), Vector2(w, body_h - 2.0 * r)), color)
	for c in [Vector2(r, r), Vector2(w - r, r), Vector2(r, body_h - r), Vector2(w - r, body_h - r)]:
		draw_circle(c, r, color, true, -1.0, true)
	draw_colored_polygon(PackedVector2Array([Vector2(w * 0.22, body_h - 1.0), Vector2(w * 0.46, body_h - 1.0), Vector2(w * 0.18, h)]), color)
	# Drei Punkte
	var cy: float = body_h * 0.5
	for i in range(3):
		draw_circle(Vector2(w * (0.28 + 0.22 * i), cy), body_h * 0.1, dot_color, true, -1.0, true)
