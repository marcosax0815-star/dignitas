extends Area2D

## Wer punktet, wenn der Ball hier hineinrollt (dies ist das Tor des jeweils ANDEREN).
@export var scoring_player: String = "player"
@export var goal_size: Vector2 = Vector2(40, 240)
## +1: die Torbox oeffnet sich zur +x-Seite (lokal). -1: zur -x-Seite.
@export var mouth_dir: float = 1.0
@export var color: Color = Color(1, 1, 1)
@export var line_width: float = 5.0
## Duenne Linie genau an der Torlinie (Muendung), ab der ein Treffer zaehlt.
@export var goal_line_width: float = 2.0
## Optik des Netzes im Torraum.
@export var net_spacing: float = 14.0
@export var net_color: Color = Color(1, 1, 1, 0.35)
@export var net_line_width: float = 1.0
## Radius der runden Pfosten an den beiden Enden der Torlinie. Laufen auf der Standard-
## Kollisionsebene (anders als die aeusseren Arena-Waende), damit sowohl der Ball daran
## abprallt als auch Spieler/KI nicht hindurchlaufen koennen.
@export var post_radius: float = 10.0
@export var post_bounce: float = 0.55
## Ab welcher Ballgeschwindigkeit ein Kurs Richtung Tor ueberhaupt als "Schuss" fuer die
## Paraden-Erkennung zaehlt - ein langsam heranrollender/gedribbelter Ball soll nicht schon als
## "waere ins Tor gegangen" gelten.
@export var on_target_min_speed: float = 150.0
## Wie weit in die Zukunft die aktuelle Ballgeschwindigkeit fuer die Paraden-Erkennung
## extrapoliert wird - ein Kurs, der erst in ferner Zukunft treffen wuerde, zaehlt nicht.
@export var on_target_max_time: float = 2.0
## Zeitfenster vor einem Tor, in dem die vorherige Ballberuehrung noch als Vorlage zaehlt.
@export var assist_window: float = 4.0

@onready var football: Football = get_tree().get_first_node_in_group("football") as Football

const GOAL_EXPLOSION_SCENE: PackedScene = preload("res://scenes/GoalExplosion.tscn")

@onready var collision_shape: CollisionShape2D = $CollisionShape2D

func _ready() -> void:
	add_to_group("goals")
	# Die Kollisionsform in der Szene hat eine alte, feste Groesse - hier auf das tatsaechlich
	## verwendete goal_size synchronisieren, sonst laufen Erkennung (Area2D) und die Logik
	## unten (die goal_size direkt nutzt) je nach Instanz auseinander.
	if collision_shape.shape is RectangleShape2D:
		var shape: RectangleShape2D = collision_shape.shape.duplicate()
		shape.size = goal_size
		collision_shape.shape = shape
	# Pfosten-Kollision und Torerkennung rechnet die Simulation (scripts/sim/sim.gd) - hier wird
	# nur noch gezeichnet und beim Tor die Wirkung ausgeloest (_score, von sim_runner.gd).
	queue_redraw()

## Ob der Ball bei UNVERAENDERTER aktueller Geschwindigkeit in absehbarer Zeit in DIESEM Tor
## landen wuerde - fuer die Paraden-Erkennung (football.gd::register_kick()). Rein geometrisch/
## linear extrapoliert, ignoriert Waende/Absprall dazwischen - reicht fuer den Zweck locker aus,
## da nur der Moment kurz vor einer Beruehrung relevant ist.
func is_on_target() -> bool:
	if football == null or football.sim_frozen:
		return false
	if football.sim_velocity.length() < on_target_min_speed:
		return false
	var half := goal_size / 2.0
	var mouth_x_global: float = global_position.x + mouth_dir * half.x
	var to_mouth: float = (mouth_x_global - football.global_position.x) * -mouth_dir
	var approach_speed: float = football.sim_velocity.x * -mouth_dir
	if approach_speed <= 1.0 or to_mouth <= 0.0:
		return false
	var time_to_mouth: float = to_mouth / approach_speed
	if time_to_mouth > on_target_max_time:
		return false
	var predicted_y: float = football.global_position.y + football.sim_velocity.y * time_to_mouth
	return absf(predicted_y - global_position.y) <= half.y

func _draw() -> void:
	var half := goal_size / 2.0
	var mouth_x := mouth_dir * half.x
	var back_x := -mouth_dir * half.x
	var x_min := minf(back_x, mouth_x)
	var x_max := maxf(back_x, mouth_x)

	# Netzmaschen im Torraum (Gitter aus duennen, halbtransparenten Linien).
	var x := x_min
	while x <= x_max:
		draw_line(Vector2(x, -half.y), Vector2(x, half.y), net_color, net_line_width, true)
		x += net_spacing
	var y := -half.y
	while y <= half.y:
		draw_line(Vector2(x_min, y), Vector2(x_max, y), net_color, net_line_width, true)
		y += net_spacing

	# Torrahmen: Rueckwand + Seiten, die Muendung zum Spielfeld bleibt offen.
	var points := PackedVector2Array([
		Vector2(mouth_x, -half.y),
		Vector2(back_x, -half.y),
		Vector2(back_x, half.y),
		Vector2(mouth_x, half.y),
	])
	draw_polyline(points, color, line_width, true)

	# Duenne Torlinie an der Muendung: ab hier zaehlt ein Treffer.
	draw_line(Vector2(mouth_x, -half.y), Vector2(mouth_x, half.y), color, goal_line_width, true)

	# Runde Pfosten an den Enden der Muendungslinie (passend zu den Kollisionskreisen oben).
	draw_circle(Vector2(mouth_x, -half.y), post_radius, color, true, -1.0, true)
	draw_circle(Vector2(mouth_x, half.y), post_radius, color, true, -1.0, true)

## Verhindert per round_transitioning-Check, dass ein erneutes Ueberqueren derselben Linie
## (z.B. bei einem Nachschwingen des Balls exakt an der Schwelle) den Effekt/Ball zweimal
## verschwinden laesst. spot ist die exakte Stelle an der Torlinie, an der der Ball beim
## vollstaendigen Ueberqueren berechnet wurde.
func _score(spot: Vector2) -> void:
	# Online-Clients werten nicht selbst (der Server meldet Tore), siehe sim_runner.gd.
	if MatchConfig.session_kind == MatchConfig.SessionKind.ONLINE_CLIENT:
		return
	var game_manager := get_tree().get_first_node_in_group("game_manager")
	if game_manager == null or game_manager.round_transitioning:
		return
	_credit_goal_stats()
	_trigger_goal_effect(spot)
	if game_manager.has_method("_net_event"):
		game_manager._net_event("goal_fx", [spot])
	game_manager.on_goal_scored(scoring_player)

## Ordnet Tor und ggf. Vorlage der jeweiligen Einheit zu (fuer die Tab-Uebersicht) - unabhaengig
## vom teambasierten Punktestand oben, der weiterhin nur "player"/"ai" kennt. target_goal_x der
## Einheit muss zu diesem Tor passen: bei einem Eigentor (letzte Beruehrung kam von einem
## Verteidiger dieses Tors) wird niemandem persoenlich ein Tor/eine Vorlage gutgeschrieben, der
## Team-Punktestand zaehlt trotzdem ganz normal weiter.
func _credit_goal_stats() -> void:
	if football == null:
		return
	var scorer: Node = football.last_toucher
	if scorer == null or not is_equal_approx(scorer.target_goal_x, global_position.x):
		return
	scorer.stat_goals += 1

	var assister: Node = football.previous_toucher
	if assister == null or assister == scorer:
		return
	if not is_equal_approx(assister.target_goal_x, global_position.x):
		return
	if football.sim_time - football.previous_touch_time <= assist_window:
		assister.stat_assists += 1

## Der Ball verschwindet sofort (samt Einfrieren, damit er waehrend der freien Laufzeit nach
## dem Tor nicht unsichtbar weitergeschubst wird) und ein Partikelausbruch markiert die
## exakte Stelle an der Torlinie. Der Ball wird erst wieder sichtbar, wenn die Wiederholung
## startet. Die Kamera bleibt bewusst einfach beim Spieler - kein Wegreissen waehrend der
## Zeit, in der man nach dem Tor noch normal weiterspielen kann.
func _trigger_goal_effect(spot: Vector2) -> void:
	if football == null:
		return
	var explosion := GOAL_EXPLOSION_SCENE.instantiate()
	# Position VOR add_child() setzen: add_child() loest _ready() sofort aus, und dort startet
	# die Explosion ihre Partikel - waere die Position erst danach gesetzt, wuerde sie am
	# Default (0,0) statt an der Torlinie feuern (das war der eigentliche Bug).
	explosion.position = spot
	football.get_parent().add_child(explosion)
	football.visible = false
