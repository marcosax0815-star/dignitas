extends Node2D

@export var margin: float = 60.0
@export var arrow_length: float = 22.0
@export var arrow_width: float = 14.0
@export var color: Color = Color(1, 1, 1)

var football: Football = null
## Auf dem Handy groesser (setzt hud.gd).
var ui_scale: float = 1.0

func _ready() -> void:
	football = get_tree().get_first_node_in_group("football") as Football

func _process(_delta: float) -> void:
	queue_redraw()

func _draw() -> void:
	if football == null:
		return
	var camera := get_viewport().get_camera_2d()
	if camera == null:
		return

	var viewport_size := get_viewport_rect().size
	var center := viewport_size / 2.0
	# get_screen_center_position() statt global_position: die rohe Transform kann durch
	# Kamera-Smoothing und vor allem die Kamera-Limits (nahe Feldrand) von dem abweichen, was
	# tatsaechlich zu sehen ist - das hat den Pfeil in die falsche Richtung zeigen lassen.
	var screen_pos := center + (football.global_position - camera.get_screen_center_position()) * camera.zoom
	var ball_screen_radius := football.radius * camera.zoom.x

	var half := center - Vector2(margin, margin) + Vector2(ball_screen_radius, ball_screen_radius)
	var on_screen := absf(screen_pos.x - center.x) <= half.x and absf(screen_pos.y - center.y) <= half.y
	if on_screen:
		return

	var dir := (screen_pos - center).normalized()
	var t := minf(half.x / maxf(absf(dir.x), 0.0001), half.y / maxf(absf(dir.y), 0.0001))
	var pos := center + dir * t
	var angle := dir.angle()

	var al: float = arrow_length * ui_scale
	var aw: float = arrow_width * ui_scale
	var points := PackedVector2Array([
		pos + Vector2(al, 0).rotated(angle),
		pos + Vector2(-al * 0.6, aw * 0.5).rotated(angle),
		pos + Vector2(-al * 0.6, -aw * 0.5).rotated(angle),
	])
	draw_colored_polygon(points, color)
