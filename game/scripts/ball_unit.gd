extends RigidBody2D
class_name BallUnit

## Gemeinsame Basis fuer Spieler und KI. Seit der eigenen, deterministischen Physik
## (scripts/sim/sim.gd) ist dieser Node nur noch ANZEIGE: die Position kommt jeden Tick aus der
## Simulation (scripts/sim/sim_runner.gd). Godots Physik ist fuer ihn komplett abgeschaltet.
##
## Die Bewegungswerte hier werden beim Matchstart an die Simulation uebergeben (Player.tscn und
## AIOpponent.tscn setzen eigene Werte) - so bleiben Spieler/KI weiterhin im Editor einstellbar.

## Bewusst niedrig: ein frisch reagierender Verteidiger (z.B. nach einer Finte) startet
## spuerbar langsamer als jemand, der schon in Fahrt ist.
@export var start_speed: float = 55.0
@export var max_speed: float = 380.0
## Wie schnell sich die tatsaechliche Geschwindigkeit an die Ziel-Geschwindigkeit annaehert (Einheiten/s^2).
@export var acceleration: float = 2400.0
## Wie schnell man beim Loslassen der Bewegungstasten abbremst (Einheiten/s^2).
@export var stop_deceleration: float = 350.0
## Reichweite ueber den Kontakt hinaus, in der der Ball noch getroffen wird (siehe Sim.KICK_RANGE).
@export var kick_range: float = 8.0
@export var radius: float = 40.0
## X-Position des eigenen bzw. des Ziel-Tors. Wird beim Matchstart von match_setup.gd fuer
## ALLE Einheiten gesetzt, damit KIs erkennen koennen, wer im eigenen Team ist.
@export var own_goal_x: float = 0.0
@export var target_goal_x: float = 0.0
@export var color: Color = Color(1, 1, 1)
@export var outline_color: Color = Color(1, 1, 1)
@export var outline_width: float = 3.0
## Online-Slot (0..3), offline -1.
@export var unit_id: int = -1

## Name klein unter der Figur (leer = keiner). Menschen: ihr gewaehlter Name, KIs: "AI".
var display_name: String = "":
	set(v):
		display_name = v
		queue_redraw()
## Groesse der Namen (Spielwelt-Einheiten). hud.gd setzt name_scale - auf dem Handy groesser.
const NAME_FONT: FontFile = preload("res://fonts/Orbitron.ttf")
const NAME_FONT_SIZE: float = 19.0
static var name_scale: float = 1.0

var football: Football = null
var start_position: Vector2
## Index dieser Einheit in der Simulation (von sim_runner.gd gesetzt).
var sim_index: int = -1
## Aktuelle Geschwindigkeit laut Simulation (Pixel/s) - nur zum Lesen.
var sim_velocity: Vector2 = Vector2.ZERO

## Live-Statistik fuer die Tab-Uebersicht (stats_overlay.gd), pro Match.
var stat_goals: int = 0
var stat_assists: int = 0
var stat_saves: int = 0

func _ready() -> void:
	# Reine Anzeige: keine Godot-Physik, keine Kollisionen (macht alles die Simulation).
	gravity_scale = 0.0
	lock_rotation = true
	freeze_mode = RigidBody2D.FREEZE_MODE_STATIC
	freeze = true
	collision_layer = 0
	collision_mask = 0
	add_to_group("units")
	start_position = global_position
	football = get_tree().get_first_node_in_group("football") as Football
	queue_redraw()

func _draw() -> void:
	draw_circle(Vector2.ZERO, radius, color, true, -1.0, true)
	draw_arc(Vector2.ZERO, radius - outline_width / 2.0, 0, TAU, 48, outline_color, outline_width, true)
	_draw_name()

## Name mittig unter der Figur, mit dunklem Rand damit er auf jedem Untergrund lesbar ist.
func _draw_name() -> void:
	if display_name.is_empty():
		return
	var fs: int = roundi(NAME_FONT_SIZE * name_scale)
	var ts: Vector2 = NAME_FONT.get_string_size(display_name, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var pos := Vector2(-ts.x / 2.0, radius + 6.0 + fs * 0.85)
	draw_string_outline(NAME_FONT, pos, display_name, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, maxi(3, roundi(fs * 0.3)), Color(0.02, 0.02, 0.05, 0.75))
	draw_string(NAME_FONT, pos, display_name, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(1, 1, 1, 0.9))

## Ob der Ball nah genug dran ist, um ihn zu treffen (gleiche Grenze wie die Simulation).
func is_near_ball() -> bool:
	if football == null:
		return false
	return (football.global_position - global_position).length() <= radius + football.radius + kick_range
