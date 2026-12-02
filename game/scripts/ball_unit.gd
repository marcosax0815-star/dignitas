extends RigidBody2D
class_name BallUnit

## Bewusst niedrig: ein frisch reagierender Verteidiger (z.B. nach einer Finte) startet
## spuerbar langsamer als jemand, der schon in Fahrt ist.
@export var start_speed: float = 55.0
@export var max_speed: float = 380.0
## Deutlich laenger als frueher: wer schon in eine Richtung unterwegs ist und sie beibehaelt,
## hat einen echten Tempovorteil gegenueber jemandem, der gerade erst reagiert/umlenkt -
## dadurch lohnt sich ein sauberer Antritt/Vorbeigehen mehr als stures Hinterherlaufen.
@export var acceleration_time: float = 0.7
@export var acceleration_curve: float = 1.8
## Wie schnell sich die tatsaechliche Geschwindigkeit an die Ziel-Geschwindigkeit annaehert (Einheiten/s^2). Klein = trage, gross = fast instant.
@export var acceleration: float = 2400.0
## Wie schnell man beim Loslassen der Bewegungstasten abbremst (Einheiten/s^2). Bewusst
## niedriger als vorher: wer bei einer Finte falsch abbiegt/anhaelt, rutscht spuerbar weiter
## in die falsche Richtung, statt sofort wieder mithalten zu koennen.
@export var stop_deceleration: float = 350.0
@export var kick_range: float = 8.0
## Schussstaerke bei jedem Schuss (kein Aufladen mehr, immer voller Wumms).
@export var kick_impulse: float = 1450.0
@export var radius: float = 40.0
## X-Position des eigenen bzw. des Ziel-Tors. Wird beim Matchstart von match_setup.gd fuer
## ALLE Einheiten (auch den menschlichen Spieler) gesetzt, damit KIs erkennen koennen, wer
## im eigenen Team ist - unabhaengig davon, ob es sich um eine KI oder den Menschen handelt.
@export var own_goal_x: float = 0.0
@export var target_goal_x: float = 0.0
@export var color: Color = Color(1, 1, 1)
@export var outline_color: Color = Color(1, 1, 1)
@export var outline_width: float = 3.0
## Stabiler Schluessel fuer den Online-Snapshot-Kanal (server_broadcast.gd): match_setup.gd
## vergibt ihn pro Slot (0..3), damit sich Einheiten ueber zwei unabhaengig gestartete
## Prozesse hinweg zuverlaessig zuordnen lassen. -1 = nicht online (offline egal).
@export var unit_id: int = -1

var football: Football = null
var start_position: Vector2
var ramp_elapsed: float = 0.0
var last_move_direction: Vector2 = Vector2.ZERO

## Live-Statistik fuer die Tab-Uebersicht (siehe stats_overlay.gd) - zaehlt nur waehrend des
## laufenden Matches, wird nicht ueber reset_to_start() zurueckgesetzt (soll ja pro Match und
## nicht pro Spielrunde/Tor zaehlen).
var stat_goals: int = 0
var stat_assists: int = 0
var stat_saves: int = 0

func _ready() -> void:
	gravity_scale = 0.0
	linear_damp = 1.4
	lock_rotation = true
	mass = 2.0
	var mat := PhysicsMaterial.new()
	mat.friction = 0.0
	mat.bounce = 0.15
	physics_material_override = mat
	add_to_group("units")
	start_position = global_position
	football = get_tree().get_first_node_in_group("football") as Football
	queue_redraw()

func _draw() -> void:
	draw_circle(Vector2.ZERO, radius, color, true, -1.0, true)
	draw_arc(Vector2.ZERO, radius - outline_width / 2.0, 0, TAU, 48, outline_color, outline_width, true)

func move(direction: Vector2) -> void:
	var delta: float = get_physics_process_delta_time()
	if direction.length() > 0.0:
		direction = direction.normalized()

		if last_move_direction != Vector2.ZERO:
			var turn_dot: float = last_move_direction.dot(direction)
			if turn_dot < 0.0:
				# Weich statt hart: bei einer vollen Kehrtwende (dot=-1) geht der Tempo-Vorlauf
				# komplett verloren (Feinten bleiben stark bestraft), bei einer knappen Wende
				# knapp ueber 90 Grad (dot nahe 0) bleibt fast alles erhalten - eine leichte
				# Kurskorrektur soll sich nicht wie ein Vollstopp anfuehlen.
				ramp_elapsed *= clampf(1.0 + turn_dot, 0.0, 1.0)
		last_move_direction = direction

		ramp_elapsed = minf(ramp_elapsed + delta, acceleration_time)
		var t: float = ramp_elapsed / acceleration_time
		var eased_t: float = (pow(acceleration_curve, t) - 1.0) / (acceleration_curve - 1.0)
		var speed_cap: float = lerp(start_speed, max_speed, eased_t)

		# Leichtes Angleiten an die Ziel-Geschwindigkeit statt hartem Sprung, aber immer noch
		# unabhaengig von Zusammenstoessen mit anderen Einheiten.
		linear_velocity = linear_velocity.move_toward(direction * speed_cap, acceleration * delta)
	else:
		# Minimaler Slide statt Sofort-Stopp: bremst schnell, aber nicht schlagartig aus.
		linear_velocity = linear_velocity.move_toward(Vector2.ZERO, stop_deceleration * delta)
		ramp_elapsed = 0.0
		last_move_direction = Vector2.ZERO

## Ob der Ball nah genug dran ist, um ihn zu treffen.
func is_near_ball() -> bool:
	if football == null:
		return false
	var to_ball: Vector2 = football.global_position - global_position
	return to_ball.length() <= radius + football.radius + kick_range

## Der Ball fliegt IMMER entlang der Linie Einheiten-Mittelpunkt -> Ball-Mittelpunkt.
## power_fraction skaliert die Staerke (1.0 = voller Schuss, kleiner = kontrollierterer Pass).
func try_kick(power_fraction: float = 1.0) -> void:
	if football == null:
		return
	var to_ball: Vector2 = football.global_position - global_position
	if to_ball.length() <= radius + football.radius + kick_range:
		# VOR dem Impuls registrieren: register_kick() prueft den Ball-Kurs vor dieser
		# Geschwindigkeitsaenderung (fuer die Paraden-Erkennung) und merkt sich diese Einheit
		# als letzte Beruehrung (fuer die Vorlagen-Erkennung bei einem spaeteren Tor).
		football.register_kick(self)
		football.apply_central_impulse(to_ball.normalized() * kick_impulse * power_fraction)

func reset_to_start() -> void:
	global_position = start_position
	rotation = 0.0
	linear_velocity = Vector2.ZERO
	angular_velocity = 0.0
	ramp_elapsed = 0.0
	last_move_direction = Vector2.ZERO
	PhysicsServer2D.body_set_state(get_rid(), PhysicsServer2D.BODY_STATE_TRANSFORM, Transform2D(0.0, start_position))
	PhysicsServer2D.body_set_state(get_rid(), PhysicsServer2D.BODY_STATE_LINEAR_VELOCITY, Vector2.ZERO)
	PhysicsServer2D.body_set_state(get_rid(), PhysicsServer2D.BODY_STATE_ANGULAR_VELOCITY, 0.0)
