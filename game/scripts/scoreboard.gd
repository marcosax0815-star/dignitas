extends Node2D

## Punktestand als schraeges Parallelogramm-Banner statt einem einfachen Text-Label -
## zwei Haelften (Spieler/KI), durch eine schraege Trennlinie im selben Winkel wie die
## Aussenkanten geteilt, mit kleinen Zierlinien an den Ecken fuer den Sci-Fi-HUD-Look.

const FONT: FontFile = preload("res://fonts/Orbitron.ttf")

@export var banner_width: float = 420.0
@export var banner_height: float = 52.0
## Wie stark die Seiten/die Trennlinie schraeg verlaufen.
@export var slant: float = 22.0
@export var background_color: Color = Color(0.04, 0.05, 0.08, 0.88)
@export var accent_color: Color = Color(1, 1, 1, 0.9)
@export var line_width: float = 2.5
@export var flourish_length: float = 15.0
@export var label_font_size: int = 13
@export var score_font_size: int = 24

var player_score: int = 0
var ai_score: int = 0
var left_label: String = "SPIELER"
var right_label: String = "KI"

func set_score(new_player_score: int, new_ai_score: int) -> void:
	player_score = new_player_score
	ai_score = new_ai_score
	queue_redraw()

func _draw() -> void:
	var w := banner_width
	var h := banner_height
	var sk := slant
	var origin := Vector2(-w / 2.0, 0.0)

	var top_left := origin + Vector2(sk, 0.0)
	var top_right := origin + Vector2(w, 0.0)
	var bottom_right := origin + Vector2(w - sk, h)
	var bottom_left := origin + Vector2(0.0, h)
	var mid_top := origin + Vector2(w / 2.0 + sk / 2.0, 0.0)
	var mid_bottom := origin + Vector2(w / 2.0 - sk / 2.0, h)

	draw_colored_polygon(PackedVector2Array([top_left, top_right, bottom_right, bottom_left]), background_color)

	draw_polyline(PackedVector2Array([top_left, top_right, bottom_right, bottom_left, top_left]), accent_color, line_width, true)
	draw_line(mid_top, mid_bottom, accent_color, line_width, true)

	# Kleine schraege Zierlinien an den vier Aussenecken.
	draw_line(top_left, top_left + Vector2(-flourish_length, -flourish_length * 0.4), accent_color, line_width * 0.7, true)
	draw_line(top_right, top_right + Vector2(flourish_length, -flourish_length * 0.4), accent_color, line_width * 0.7, true)
	draw_line(bottom_right, bottom_right + Vector2(flourish_length, flourish_length * 0.4), accent_color, line_width * 0.7, true)
	draw_line(bottom_left, bottom_left + Vector2(-flourish_length, flourish_length * 0.4), accent_color, line_width * 0.7, true)

	# Die rechte Kante ruetscht unten (bottom_right) um sk nach innen - der Anker fuer die
	# KI-Seite wird um denselben Betrag nach links versetzt, sonst wuerde der Text (vor allem
	# die tiefer sitzende Zahl) ueber die schraege Kante hinaus abgeschnitten wirken.
	_draw_side(origin + Vector2(sk + 18.0, 0.0), left_label, str(player_score), false)
	_draw_side(origin + Vector2(w - sk - 18.0, 0.0), right_label, str(ai_score), true)

## Zeichnet Label + Zahl fuer eine Seite - rechtsbuendig fuer die KI-Seite, sonst linksbuendig,
## per Hand berechnet statt ueber draw_string()'s eigene Ausrichtung (die bei RIGHT eine
## explizite Box-Breite braucht statt einfach vom Ankerpunkt aus nach links zu wachsen).
func _draw_side(anchor: Vector2, label_text: String, score_text: String, align_right: bool) -> void:
	var label_size: Vector2 = FONT.get_string_size(label_text, HORIZONTAL_ALIGNMENT_LEFT, -1, label_font_size)
	var score_size: Vector2 = FONT.get_string_size(score_text, HORIZONTAL_ALIGNMENT_LEFT, -1, score_font_size)
	var label_pos: Vector2 = anchor + Vector2(-label_size.x if align_right else 0.0, banner_height * 0.42)
	var score_pos: Vector2 = anchor + Vector2(-score_size.x if align_right else 0.0, banner_height * 0.86)
	draw_string(FONT, label_pos, label_text, HORIZONTAL_ALIGNMENT_LEFT, -1, label_font_size, Color(1, 1, 1, 0.8))
	draw_string(FONT, score_pos, score_text, HORIZONTAL_ALIGNMENT_LEFT, -1, score_font_size, Color(1, 1, 1, 1))
