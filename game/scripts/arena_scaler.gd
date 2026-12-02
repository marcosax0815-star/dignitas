extends Node

## Skaliert die komplette Arena (Waende, Ecken, Tore, Spielfeldlinien, Kamera, Ball- und
## Spieler-Startposition) einheitlich: immer um MatchConfig.global_map_scale (alle Maps
## kleiner/groesser als Original), im 2v2-Modus zusaetzlich um MatchConfig.arena_scale_2v2
## (mehr Platz fuer 4 statt 2 Einheiten), im 3v3-Modus um MatchConfig.arena_scale_3v3
## (nochmal 10% mehr Platz fuer 6 statt 4 Einheiten).
##
## Muss als ALLERERSTES Kind unter Main stehen: mehrere betroffene Knoten (Ecken, Tore, Ball,
## Spieler) uebernehmen Position/Groesse in ihrem eigenen _ready() einmalig in Kollisions-
## formen bzw. start_position - laeuft dieses Script danach, ist es zu spaet, sie noch zu
## skalieren.

func _ready() -> void:
	var s: float = MatchConfig.global_map_scale
	if MatchConfig.mode == "2v2":
		s *= MatchConfig.arena_scale_2v2
	elif MatchConfig.mode == "3v3":
		s *= MatchConfig.arena_scale_3v3

	var field_lines := get_node("../FieldLines")
	field_lines.field_size *= s
	field_lines.goal_gap *= s
	field_lines.center_circle_radius *= s
	field_lines.corner_inset *= s

	var wall_names := [
		"TopWall", "BottomWall", "LeftWallTop", "LeftWallBottom",
		"RightWallTop", "RightWallBottom", "LeftBackstop", "RightBackstop",
		"OuterTopWall", "OuterBottomWall", "OuterLeftWall", "OuterRightWall",
	]
	# Mehrere Waende teilen sich dieselbe CollisionShape2D-Ressource - jede Shape darf nur
	# einmal skaliert werden, sonst wuerde sie beim zweiten Treffer nochmal multipliziert.
	var scaled_shapes: Array = []
	for wall_name in wall_names:
		var wall := get_node("../" + wall_name)
		wall.position *= s
		var collision_shape: CollisionShape2D = wall.get_node("CollisionShape2D")
		if not scaled_shapes.has(collision_shape.shape):
			collision_shape.shape.size *= s
			scaled_shapes.append(collision_shape.shape)

	for corner_name in ["CornerTL", "CornerTR", "CornerBL", "CornerBR"]:
		var corner := get_node("../" + corner_name)
		corner.position *= s
		corner.size *= s

	get_node("../Football").position *= s

	var player := get_node("../Player")
	player.position *= s
	# Zoom bewusst UNVERAENDERT lassen (wie bei 1v1) - man sieht im 2v2 also proportional
	# weniger vom (groesseren) Feld auf einmal, nur die Kamera-Limits wachsen mit, damit man
	# weiterhin ueberallhin folgen/laufen kann.
	var camera: Camera2D = player.get_node("Camera2D")
	camera.limit_left = int(camera.limit_left * s)
	camera.limit_top = int(camera.limit_top * s)
	camera.limit_right = int(camera.limit_right * s)
	camera.limit_bottom = int(camera.limit_bottom * s)

	for goal_name in ["LeftGoal", "RightGoal"]:
		var goal := get_node("../" + goal_name)
		goal.position *= s
		goal.goal_size *= s
