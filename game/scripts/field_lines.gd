extends Node2D

@export var field_size: Vector2 = Vector2(1600, 900)
@export var goal_gap: float = 240.0
@export var line_color: Color = Color(1, 1, 1)
@export var line_width: float = 4.0
@export var center_circle_radius: float = 80.0
## Wie weit die geraden Randlinien vor jeder Ecke aufhoeren - muss zur "size" der
## Eckrundung (corner_triangle.gd) passen, sonst ueberlappt die gerade Linie mit der Rundung
## und erzeugt einen sichtbaren eckigen Knick statt eines glatten Uebergangs.
@export var corner_inset: float = 0.0

func _ready() -> void:
	queue_redraw()

func _draw() -> void:
	var gap_start := (field_size.y - goal_gap) / 2.0
	var gap_end := field_size.y - gap_start
	var inset := corner_inset

	draw_line(Vector2(inset, 0), Vector2(field_size.x - inset, 0), line_color, line_width, true)
	draw_line(Vector2(inset, field_size.y), Vector2(field_size.x - inset, field_size.y), line_color, line_width, true)

	draw_line(Vector2(0, inset), Vector2(0, gap_start), line_color, line_width, true)
	draw_line(Vector2(0, gap_end), Vector2(0, field_size.y - inset), line_color, line_width, true)

	draw_line(Vector2(field_size.x, inset), Vector2(field_size.x, gap_start), line_color, line_width, true)
	draw_line(Vector2(field_size.x, gap_end), Vector2(field_size.x, field_size.y - inset), line_color, line_width, true)

	draw_line(Vector2(field_size.x / 2.0, 0), Vector2(field_size.x / 2.0, field_size.y), line_color, line_width, true)
	draw_arc(field_size / 2.0, center_circle_radius, 0, TAU, 64, line_color, line_width, true)
