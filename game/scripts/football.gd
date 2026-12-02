extends RigidBody2D
class_name Football

## Fester Schluessel fuer den Online-Snapshot-Kanal (server_broadcast.gd) - der Ball ist immer
## dieser eine Wert, im Unterschied zu BallUnit.unit_id (0..3, pro Spieler-Slot).
const NETWORK_UNIT_ID: int = -1

@export var radius: float = 18.0
@export var color: Color = Color(0.3, 0.3, 0.3)
@export var outline_color: Color = Color(1, 1, 1)
@export var outline_width: float = 2.5

var start_position: Vector2
## Position am Ende des VORHERIGEN Physik-Ticks. Damit koennen Tore per Bewegungsstrecke
## statt per Einzelframe-Ueberlapp erkannt werden - das faengt auch sehr schnelle Schuesse,
## die sonst am selben Tick in eine Torzone hinein- und wieder herausfliegen wuerden.
var previous_position: Vector2 = Vector2.ZERO
var _last_captured_position: Vector2 = Vector2.ZERO

## Die letzten beiden Ball-Beruehrungen (Einheit + Zeitpunkt) - fuer die Tab-Uebersicht
## (stats_overlay.gd): goal.gd liest daraus bei einem Tor ab, wer getroffen hat (last_toucher)
## und wer davor zugespielt hat (previous_toucher, fuer eine moegliche Vorlage). record_touch()
## schiebt "last" nach "previous", bevor der neue Touch eingetragen wird.
var last_toucher: Node = null
var last_touch_time: float = 0.0
var previous_toucher: Node = null
var previous_touch_time: float = 0.0

func record_touch(unit: Node) -> void:
	previous_toucher = last_toucher
	previous_touch_time = last_touch_time
	last_toucher = unit
	last_touch_time = Time.get_ticks_msec() / 1000.0

## Wie record_touch(), prueft aber zusaetzlich VOR der eigentlichen Kick-Ausfuehrung (die die
## Ballgeschwindigkeit sofort aendert), ob der Ball gerade auf Kurs Richtung des EIGENEN Tors
## des Kickers war - falls ja, zaehlt das als Parade fuer diese Einheit. Das "Dazwischengehen"
## selbst ist die Parade, unabhaengig davon, wohin der Ball danach tatsaechlich fliegt.
func register_kick(unit: Node) -> void:
	for g in get_tree().get_nodes_in_group("goals"):
		if is_equal_approx(g.global_position.x, unit.own_goal_x) and g.is_on_target():
			unit.stat_saves += 1
			break
	record_touch(unit)

func _ready() -> void:
	gravity_scale = 0.0
	linear_damp = 1.1
	mass = 1.0
	continuous_cd = RigidBody2D.CCD_MODE_CAST_SHAPE
	## Layer 1 = normale Spielobjekte, Layer 2 = Waende/Ecken. Der Ball reagiert auf beide,
	## der Spieler (Standard-Mask 1) ignoriert Layer 2 und kann so aus der Arena laufen.
	collision_mask = 0b11
	var mat := PhysicsMaterial.new()
	mat.friction = 0.0
	mat.bounce = 0.15
	physics_material_override = mat
	add_to_group("football")
	start_position = global_position
	previous_position = global_position
	_last_captured_position = global_position
	queue_redraw()

func _physics_process(_delta: float) -> void:
	previous_position = _last_captured_position
	_last_captured_position = global_position

func _draw() -> void:
	draw_circle(Vector2.ZERO, radius, color, true, -1.0, true)
	draw_arc(Vector2.ZERO, radius - outline_width / 2.0, 0, TAU, 32, outline_color, outline_width, true)

func reset_to_start() -> void:
	visible = true
	global_position = start_position
	rotation = 0.0
	linear_velocity = Vector2.ZERO
	angular_velocity = 0.0
	previous_position = start_position
	_last_captured_position = start_position
	PhysicsServer2D.body_set_state(get_rid(), PhysicsServer2D.BODY_STATE_TRANSFORM, Transform2D(0.0, start_position))
	PhysicsServer2D.body_set_state(get_rid(), PhysicsServer2D.BODY_STATE_LINEAR_VELOCITY, Vector2.ZERO)
	PhysicsServer2D.body_set_state(get_rid(), PhysicsServer2D.BODY_STATE_ANGULAR_VELOCITY, 0.0)
