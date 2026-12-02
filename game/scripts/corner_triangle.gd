extends StaticBody2D

## dir zeigt an, in welche Richtung (vom Eckpunkt aus) das Feld-Innere liegt,
## z.B. (1, 1) fuer die obere linke Ecke.
@export var size: float = 70.0
@export var dir: Vector2 = Vector2(1, 1)
@export var color: Color = Color(1, 1, 1)
@export var bounce: float = 0.4
## Anzahl Segmente fuer die gerundete Ecke. Mehr = weicher/runder.
@export var segments: int = 16
## Liniendicke fuer die Zeichnung - sollte zur restlichen Feldbegrenzung (field_lines.gd)
## passen, sonst wirkt die Ecke im Vergleich viel dicker/klobiger.
@export var line_width: float = 5.0

## Baut eine gerundete Eckform statt einer scharfen Diagonale: vom Feldeckpunkt aus ueber
## zwei gerade Stuecke zu einem Viertelkreisbogen, der die Ecke abrundet.
func _build_points() -> PackedVector2Array:
	var arc_center := Vector2(dir.x * size, dir.y * size)
	var point_a := Vector2(dir.x * size, 0.0)
	var point_b := Vector2(0.0, dir.y * size)
	var angle_a := (point_a - arc_center).angle()
	var angle_b := (point_b - arc_center).angle()
	var delta_angle := angle_b - angle_a
	if delta_angle > PI:
		delta_angle -= TAU
	elif delta_angle < -PI:
		delta_angle += TAU

	var points := PackedVector2Array()
	points.append(Vector2.ZERO)
	for i in range(segments + 1):
		var t := float(i) / float(segments)
		var angle := angle_a + delta_angle * t
		points.append(arc_center + Vector2(cos(angle), sin(angle)) * size)
	return points

func _ready() -> void:
	var collision := CollisionPolygon2D.new()
	collision.polygon = _build_points()
	add_child(collision)

	var material := PhysicsMaterial.new()
	material.bounce = bounce
	material.friction = 0.2
	physics_material_override = material

	queue_redraw()

func _draw() -> void:
	# Nur die Rundung als duenne Linie zeichnen (wie die restliche Feldbegrenzung), nicht als
	# massive gefuellte Flaeche - die Kollisionsform (voller Keil, s.o.) bleibt unveraendert,
	# nur die Optik wird an die duennen Randlinien angeglichen.
	var points := _build_points()
	var arc_points := points.slice(1)
	draw_polyline(arc_points, color, line_width, true)
