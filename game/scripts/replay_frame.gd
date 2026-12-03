extends Node2D

## Kino-Rahmen waehrend der Wiederholung (Inspiration: Rocket League): dunkle Balken oben und
## unten, die kurz hereingleiten. Gleicher Sci-Fi-Look wie Punktestand/Dash-Badge: schraege
## Kanten, helle Akzentlinie, kleine Zierlinien. Oben haengt eine Lasche hinter Punktestand und
## Uhr, unten ragt eine Lasche mit "WIEDERHOLUNG" nach oben. REC (links) und der Ueberspringen-
## Button (rechts) sitzen genau mittig im unteren Balken (Position setzt hud.gd).

const FONT: FontFile = preload("res://fonts/Orbitron.ttf")

## Hoehe der Balken (ohne Lasche) - hud.gd richtet REC/Ueberspringen danach aus.
const TOP_HEIGHT: float = 56.0
const BOTTOM_HEIGHT: float = 84.0

@export var top_tab_half_width: float = 330.0
@export var top_tab_depth: float = 70.0
@export var bottom_tab_half_width: float = 210.0
@export var bottom_tab_height: float = 26.0
@export var slant: float = 28.0
@export var outer_color: Color = Color(0.02, 0.025, 0.04, 0.96)
@export var inner_color: Color = Color(0.04, 0.05, 0.08, 0.9)
@export var accent_color: Color = Color(1, 1, 1, 0.9)
@export var line_width: float = 2.5
@export var flourish_length: float = 14.0
@export var title_text: String = "WIEDERHOLUNG"
@export var title_font_size: int = 20
## Wie schnell die Balken herein-/hinausgleiten (Anteil pro Sekunde).
@export var slide_speed: float = 5.0

var _shown: bool = false
var _t: float = 0.0

func _ready() -> void:
	visible = false

func show_frame() -> void:
	_shown = true
	visible = true

func hide_frame() -> void:
	_shown = false

func _process(delta: float) -> void:
	var target: float = 1.0 if _shown else 0.0
	_t = move_toward(_t, target, slide_speed * delta)
	if _t <= 0.0 and not _shown:
		visible = false
	queue_redraw()

func _draw() -> void:
	var size: Vector2 = get_viewport_rect().size
	var e: float = 1.0 - pow(1.0 - _t, 3.0)   # weiches Abbremsen
	var w: float = size.x
	var cx: float = w / 2.0

	# --- oben: Balken mit Lasche nach unten (hinter Punktestand + Uhr) ---
	var top_shift: float = -(TOP_HEIGHT + top_tab_depth + 10.0) * (1.0 - e)
	var th: float = TOP_HEIGHT + top_shift
	var tab_bottom: float = TOP_HEIGHT + top_tab_depth + top_shift
	var top_edge := PackedVector2Array([
		Vector2(0.0, th),
		Vector2(cx - top_tab_half_width - slant, th),
		Vector2(cx - top_tab_half_width, tab_bottom),
		Vector2(cx + top_tab_half_width, tab_bottom),
		Vector2(cx + top_tab_half_width + slant, th),
		Vector2(w, th),
	])
	_draw_band(top_edge, top_shift, true)

	# --- unten: Balken mit Lasche nach oben ("WIEDERHOLUNG") ---
	var bottom_shift: float = (BOTTOM_HEIGHT + bottom_tab_height + 10.0) * (1.0 - e)
	var by: float = size.y - BOTTOM_HEIGHT + bottom_shift
	var tab_top: float = by - bottom_tab_height
	var bottom_edge := PackedVector2Array([
		Vector2(0.0, by),
		Vector2(cx - bottom_tab_half_width - slant, by),
		Vector2(cx - bottom_tab_half_width, tab_top),
		Vector2(cx + bottom_tab_half_width, tab_top),
		Vector2(cx + bottom_tab_half_width + slant, by),
		Vector2(w, by),
	])
	_draw_band(bottom_edge, size.y + bottom_shift, false)

	var title_size: Vector2 = FONT.get_string_size(title_text, HORIZONTAL_ALIGNMENT_LEFT, -1, title_font_size)
	var title_pos := Vector2(cx - title_size.x / 2.0, tab_top + (bottom_tab_height + BOTTOM_HEIGHT) * 0.5 + title_size.y * 0.3)
	draw_string(FONT, title_pos, title_text, HORIZONTAL_ALIGNMENT_LEFT, -1, title_font_size, Color(1, 1, 1, 0.92 * e))

## Flaeche zwischen Bildschirmrand (screen_y) und der Innenkante `edge`, mit Verlauf (aussen dunkler)
## und heller Akzentlinie entlang der Innenkante.
func _draw_band(edge: PackedVector2Array, screen_y: float, is_top: bool) -> void:
	var pts := PackedVector2Array()
	var cols := PackedColorArray()
	var w: float = edge[edge.size() - 1].x
	pts.append(Vector2(0.0, screen_y))
	cols.append(outer_color)
	for p in edge:
		pts.append(p)
		cols.append(inner_color)
	pts.append(Vector2(w, screen_y))
	cols.append(outer_color)
	draw_polygon(pts, cols)

	draw_polyline(edge, accent_color, line_width, true)
	# Zierlinien an den Knicken der Lasche (zeigen schraeg nach aussen, wie beim Punktestand).
	var dir: float = 1.0 if is_top else -1.0
	var fl: float = flourish_length
	draw_line(edge[2], edge[2] + Vector2(-fl, dir * fl * 0.4), accent_color, line_width * 0.7, true)
	draw_line(edge[3], edge[3] + Vector2(fl, dir * fl * 0.4), accent_color, line_width * 0.7, true)
	# Kurze Doppellinie als Akzent an beiden Aussenenden.
	var off: float = -6.0 * dir
	draw_line(Vector2(24.0, edge[0].y + off), Vector2(edge[1].x * 0.35, edge[0].y + off), Color(accent_color, 0.35), 1.5, true)
	draw_line(Vector2(w - 24.0, edge[0].y + off), Vector2(w - (w - edge[4].x) * 0.35, edge[0].y + off), Color(accent_color, 0.35), 1.5, true)
