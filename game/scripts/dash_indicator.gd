extends Node2D

## Gleicher Sci-Fi-Look wie das Punktestand-Banner (siehe scoreboard.gd): ein schraeges Badge
## mit dunklem Hintergrund, hellem Rand, kleinen Zierlinien an den Ecken und einem
## Orbitron-Schriftzug - statt des vorherigen schlichten Kreis-Badges.

const FONT: FontFile = preload("res://fonts/Orbitron.ttf")

@export var margin: float = 40.0
@export var badge_size: float = 84.0
@export var icon_radius: float = 34.0
## Wie stark die Seiten schraeg verlaufen - proportional kleiner als beim Punktestand-Banner,
## da das Badge insgesamt kleiner ist.
@export var slant: float = 14.0
@export var background_color: Color = Color(0.04, 0.05, 0.08, 0.88)
@export var accent_color: Color = Color(1, 1, 1, 0.9)
@export var line_width: float = 2.5
@export var flourish_length: float = 10.0
@export var label_font_size: int = 12
@export var icon_color: Color = Color(1, 1, 1, 0.95)
## Graue Flaeche, die im Uhrzeigersinn abschmilzt, waehrend der Dash-Cooldown laeuft - deutlich
## heller als background_color, damit gut erkennbar bleibt, wie viel Cooldown noch uebrig ist.
@export var cooldown_overlay_color: Color = Color(0.62, 0.62, 0.65, 0.75)

var player: Node = null

func _process(_delta: float) -> void:
	# Online wird die eigene Figur erst nach dem Laden erzeugt - deshalb laufend nachsehen, welche
	# Einheit der eigene Spieler ist (vom Rechner gesteuert und Teil der Simulation).
	if player == null or not is_instance_valid(player) or not _is_own(player):
		player = null
		for u in get_tree().get_nodes_in_group("units"):
			if _is_own(u):
				player = u
				break
	queue_redraw()

func _is_own(u: Node) -> bool:
	return "dash_cooldown_timer" in u and u.get("is_local_human") == true and u.get("sim_index") != -1

func _draw() -> void:
	# Auf dem Handy zeigt der DASH-Button selbst die Abklingzeit - dann hier nichts doppelt.
	var touch: Node = get_tree().get_first_node_in_group("touch_controls")
	if touch and touch.visible:
		return
	var viewport_size := get_viewport_rect().size
	var half := badge_size / 2.0
	var center := viewport_size - Vector2(margin, margin) - Vector2(half, half)
	var origin := center - Vector2(half, half)
	var sk := slant

	var top_left := origin + Vector2(sk, 0.0)
	var top_right := origin + Vector2(badge_size, 0.0)
	var bottom_right := origin + Vector2(badge_size - sk, badge_size)
	var bottom_left := origin + Vector2(0.0, badge_size)
	var badge_polygon := PackedVector2Array([top_left, top_right, bottom_right, bottom_left])

	draw_colored_polygon(badge_polygon, background_color)

	var cooldown_ratio := 0.0
	if player and player.dash_cooldown > 0.0:
		cooldown_ratio = clampf(player.dash_cooldown_timer / player.dash_cooldown, 0.0, 1.0)

	if cooldown_ratio > 0.0:
		_draw_radial_wipe(center, badge_polygon, cooldown_ratio, cooldown_overlay_color)

	_draw_dash_icon(center, cooldown_ratio <= 0.0)

	draw_polyline(PackedVector2Array([top_left, top_right, bottom_right, bottom_left, top_left]), accent_color, line_width, true)

	# Kleine schraege Zierlinien an den vier Aussenecken - gleicher Look wie beim Punktestand-Banner.
	draw_line(top_left, top_left + Vector2(-flourish_length, -flourish_length * 0.4), accent_color, line_width * 0.7, true)
	draw_line(top_right, top_right + Vector2(flourish_length, -flourish_length * 0.4), accent_color, line_width * 0.7, true)
	draw_line(bottom_right, bottom_right + Vector2(flourish_length, flourish_length * 0.4), accent_color, line_width * 0.7, true)
	draw_line(bottom_left, bottom_left + Vector2(-flourish_length, flourish_length * 0.4), accent_color, line_width * 0.7, true)

	var label_text := "DASH"
	var label_size: Vector2 = FONT.get_string_size(label_text, HORIZONTAL_ALIGNMENT_LEFT, -1, label_font_size)
	var label_pos := Vector2(center.x - label_size.x / 2.0, origin.y - 10.0)
	draw_string(FONT, label_pos, label_text, HORIZONTAL_ALIGNMENT_LEFT, -1, label_font_size, Color(1, 1, 1, 0.8))

## Grauer Sektor, der den verbleibenden Cooldown-Anteil zeigt (startet oben, im Uhrzeigersinn)
## und dabei das GESAMTE Badge ausfuellt statt nur einen kleineren Kreis darin: der Sektor wird
## grosszuegig ueberdimensioniert gezeichnet und dann per Geometry2D.intersect_polygons() exakt
## auf die schraege Badge-Form zugeschnitten, reicht so bis in alle vier Ecken.
func _draw_radial_wipe(center: Vector2, badge_polygon: PackedVector2Array, progress: float, color: Color) -> void:
	var radius: float = badge_size * 1.5
	var steps: int = maxi(1, int(64.0 * progress))
	var pie_points := PackedVector2Array()
	pie_points.append(center)
	for i in range(steps + 1):
		var t: float = float(i) / float(steps)
		var angle: float = -PI / 2.0 + TAU * progress * t
		pie_points.append(center + Vector2(cos(angle), sin(angle)) * radius)

	var clipped: Array = Geometry2D.intersect_polygons(pie_points, badge_polygon)
	for poly in clipped:
		draw_colored_polygon(poly, color)

## Ein einzelner, dicker Pfeil (rechteckiger Schaft + Dreieckskopf) als "Dash"-Symbol,
## als ein zusammenhaengendes Polygon fuer eine saubere Kante ohne Naht. Gedimmt,
## solange der Cooldown laeuft.
func _draw_dash_icon(center: Vector2, ready: bool) -> void:
	var col: Color = icon_color if ready else Color(icon_color.r, icon_color.g, icon_color.b, icon_color.a * 0.4)
	var arrow_length: float = icon_radius * 1.15
	var head_length: float = arrow_length * 0.48
	var shaft_length: float = arrow_length - head_length
	var head_half_height: float = icon_radius * 0.4
	var shaft_half_height: float = icon_radius * 0.17

	var tail_x: float = -arrow_length * 0.5
	var head_base_x: float = tail_x + shaft_length
	var tip_x: float = arrow_length * 0.5

	var points := PackedVector2Array([
		center + Vector2(tail_x, -shaft_half_height),
		center + Vector2(head_base_x, -shaft_half_height),
		center + Vector2(head_base_x, -head_half_height),
		center + Vector2(tip_x, 0.0),
		center + Vector2(head_base_x, head_half_height),
		center + Vector2(head_base_x, shaft_half_height),
		center + Vector2(tail_x, shaft_half_height),
	])
	draw_colored_polygon(points, col)
