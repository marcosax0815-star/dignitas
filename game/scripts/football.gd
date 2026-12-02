extends RigidBody2D
class_name Football

## Der Ball - seit der eigenen Physik (scripts/sim/sim.gd) nur noch ANZEIGE. Position,
## Geschwindigkeit und "eingefroren" kommen jeden Tick aus der Simulation (sim_runner.gd).

@export var radius: float = 18.0
@export var color: Color = Color(0.3, 0.3, 0.3)
@export var outline_color: Color = Color(1, 1, 1)
@export var outline_width: float = 2.5

var start_position: Vector2
## Geschwindigkeit laut Simulation (Pixel/s) und ob der Ball gerade ruht (nach Tor/Reset).
var sim_velocity: Vector2 = Vector2.ZERO
var sim_frozen: bool = false
## Spielzeit der Simulation in Sekunden (Tick / 120) - Bezug fuer die Beruehrungszeiten.
var sim_time: float = 0.0

## Die letzten beiden Ball-Beruehrungen (Einheit + Zeitpunkt) - fuer die Tab-Uebersicht
## (stats_overlay.gd): goal.gd liest daraus bei einem Tor ab, wer getroffen hat (last_toucher)
## und wer davor zugespielt hat (previous_toucher, fuer eine moegliche Vorlage). Werden von
## sim_runner.gd aus der Simulation uebernommen.
var last_toucher: Node = null
var last_touch_time: float = 0.0
var previous_toucher: Node = null
var previous_touch_time: float = 0.0

func _ready() -> void:
	gravity_scale = 0.0
	freeze_mode = RigidBody2D.FREEZE_MODE_STATIC
	freeze = true
	collision_layer = 0
	collision_mask = 0
	add_to_group("football")
	start_position = global_position
	queue_redraw()

func _draw() -> void:
	draw_circle(Vector2.ZERO, radius, color, true, -1.0, true)
	draw_arc(Vector2.ZERO, radius - outline_width / 2.0, 0, TAU, 32, outline_color, outline_width, true)
