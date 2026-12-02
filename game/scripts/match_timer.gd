extends Node2D

## Kleines Badge im selben Sci-Fi-Look wie das Punktestand-Banner (scoreboard.gd) und das
## Dash-Badge (dash_indicator.gd): zeigt die verbleibende Matchzeit im Format m:ss. Waehrend
## der Sudden-Death-Verlaengerung zeigt es stattdessen die verstrichene Ueberzeit als "+m:ss".

const FONT: FontFile = preload("res://fonts/Orbitron.ttf")

@export var badge_width: float = 130.0
@export var badge_height: float = 36.0
@export var slant: float = 10.0
@export var background_color: Color = Color(0.04, 0.05, 0.08, 0.88)
@export var accent_color: Color = Color(1, 1, 1, 0.9)
@export var line_width: float = 2.0
@export var font_size: int = 20
## Ab dieser verbleibenden Zeit (Sekunden) faerbt sich die Anzeige warnend rot.
@export var low_time_threshold: float = 30.0
@export var low_time_color: Color = Color(1.0, 0.35, 0.3, 1.0)

var _display_text: String = "4:00"
var _low_time: bool = false

func set_time_remaining(seconds: float) -> void:
	var total: int = maxi(0, int(ceil(seconds)))
	_display_text = "%d:%02d" % [total / 60, total % 60]
	_low_time = seconds <= low_time_threshold
	queue_redraw()

## "+m:ss" wie die Nachspielzeit-Anzeige in echten Fussballuebertragungen - bleibt im selben
## kompakten Format wie die reguläre Countdown-Anzeige, statt eines langen Textlabels, das aus
## dem schmalen Badge herauslaufen wuerde.
func set_overtime_elapsed(seconds: float) -> void:
	var total: int = maxi(0, int(seconds))
	_display_text = "+%d:%02d" % [total / 60, total % 60]
	_low_time = true
	queue_redraw()

func _draw() -> void:
	var w := badge_width
	var h := badge_height
	var sk := slant
	var origin := Vector2(-w / 2.0, 0.0)

	var top_left := origin + Vector2(sk, 0.0)
	var top_right := origin + Vector2(w, 0.0)
	var bottom_right := origin + Vector2(w - sk, h)
	var bottom_left := origin + Vector2(0.0, h)

	draw_colored_polygon(PackedVector2Array([top_left, top_right, bottom_right, bottom_left]), background_color)
	draw_polyline(PackedVector2Array([top_left, top_right, bottom_right, bottom_left, top_left]), accent_color, line_width, true)

	var text_color: Color = low_time_color if _low_time else Color(1, 1, 1, 1)
	var text_size: Vector2 = FONT.get_string_size(_display_text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var text_pos := Vector2(-text_size.x / 2.0, h * 0.72)
	draw_string(FONT, text_pos, _display_text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, text_color)
