extends Control

## Zeichnet den roten Punkt direkt (statt ueber ein Textzeichen), damit er unabhaengig von
## Font-Baseline-Eigenheiten exakt vertikal mittig sitzt. Laesst ihn sanft auf- und abblenden,
## wie eine klassische Kamera-Aufnahmeanzeige.
@export var pulse_speed: float = 3.0
@export var min_alpha: float = 0.3
@export var max_alpha: float = 1.0
@export var dot_radius: float = 10.0
@export var dot_color: Color = Color(1, 0.1, 0.1, 1)

var _alpha: float = 1.0

func _process(_delta: float) -> void:
	var t: float = (sin(Time.get_ticks_msec() / 1000.0 * pulse_speed) + 1.0) / 2.0
	_alpha = lerp(min_alpha, max_alpha, t)
	queue_redraw()

func _draw() -> void:
	var c: Color = dot_color
	c.a = _alpha
	draw_circle(Vector2(dot_radius, size.y / 2.0), dot_radius, c, true, -1.0, true)
