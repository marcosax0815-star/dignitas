extends BallUnit
class_name AIOpponent

@export var kick_cooldown: float = 0.6
## Wie weit sich die KI beim Anlaufen tendenziell hinter den Ball stellt (aus Sicht der
## Angriffs- bzw. Passrichtung), statt ihn frontal anzulaufen.
@export var approach_offset: float = 50.0
## Sicherheitsabstand zur eigenen Torlinie, den der Anlauf-Zielpunkt bei einem Torschuss
## mindestens einhaelt. Ohne das laeuft die KI, wenn der Ball nah am eigenen Tor liegt, auf
## dem Weg "hinter den Ball" direkt durch ihn hindurch und schiebt ihn dabei ins eigene Netz.
@export var own_goal_safety_margin: float = 40.0
## Ab wann ein Schuss/Pass als "zu sehr rueckwaerts" (relativ zum jeweiligen Ziel) gilt und
## deshalb unterlassen wird.
@export var min_forward_kick_dot: float = -0.2
## Wie weit vorne (Richtung Ziel-Tor, 0 = auf Ballhoehe, 1 = auf Tor-Hoehe) sich eine
## freilaufende Einheit bei eigenem Ballbesitz positioniert.
@export var support_advance: float = 0.35
## Seitlicher Abstand von der Feldmitte, den sich eine freilaufende Einheit sucht - auf der
## Seite, auf der der Ball gerade NICHT ist, um eine breite Anspielstation zu bieten.
@export var support_spread: float = 350.0
@export var field_center_y: float = 720.0
@export var field_height: float = 1440.0
## Ab welcher Entfernung zum Ziel-Tor die KI lieber zu einem Mitspieler passt statt selbst
## draufzuhalten (nur relevant, wenn sie ueberhaupt einen Mitspieler hat).
@export var pass_preference_distance: float = 700.0
## Staerke eines Passes relativ zu einem vollen Schuss (1.0 waere gleich stark).
@export var pass_power: float = 0.55
## Menschliche Ungenauigkeit beim Anlaufen/Zielen (Welteinheiten Streuung). 0 = perfekt.
@export var aim_error: float = 20.0
## Wie oft die KI ihre Entscheidung (Bewegung + Ziel) neu ueberdenkt, statt jeden Physik-Tick
## perfekt zu reagieren - simuliert eine menschliche Reaktionszeit.
@export var reaction_time: float = 0.15
## Zufaellige Schwankung obendrauf, pro KI unterschiedlich, damit zwei KIs nicht im
## Gleichschritt/synchron wirken.
@export var reaction_time_jitter: float = 0.1
## Ab dieser Ballgeschwindigkeit gilt der Ball als "schnell ankommend" - ein Mensch koennte
## darauf nicht sofort reagieren und braucht erst einen Moment, bevor er draufhaelt.
@export var fast_ball_speed_threshold: float = 260.0
## Zusaetzliche Reaktionsverzoegerung, bevor ein schnell ankommender Ball gekickt werden darf
## (ab dem Moment, in dem er in Reichweite kommt). Bei langsamen/ruhenden Baellen (z.B. beim
## Dribbeln) gilt keine Verzoegerung, da die KI da schon laengst "vorbereitet" ist.
@export var fast_ball_reaction_delay: float = 0.18

var kick_timer: float = 0.0
var _reaction_timer: float = 0.0
var _cached_direction: Vector2 = Vector2.ZERO
var _cached_is_pass: bool = false
var _cached_aim_pos: Vector2 = Vector2.ZERO
## Wie lange der Ball schon ununterbrochen in Kick-Reichweite ist. -1 = gerade nicht in Reichweite.
var _ball_in_range_timer: float = -1.0

func _ready() -> void:
	super._ready()
	# Kleine, pro Einheit zufaellige Persoenlichkeit, damit zwei KIs sich nicht wie Klone
	# identisch verhalten, selbst wenn ihre Situation symmetrisch ist.
	approach_offset *= randf_range(0.85, 1.15)
	support_spread *= randf_range(0.85, 1.15)
	kick_cooldown *= randf_range(0.9, 1.15)
	pass_preference_distance *= randf_range(0.85, 1.15)

## Seit der eigenen Physik (scripts/sim/sim.gd) bewegt sich die KI nicht mehr selbst, sondern
## liefert - wie ein Mensch an der Tastatur - jeden Tick eine Eingabe (8-Richtungen + ggf.
## Schuss mit Staerke). sim_runner.gd ruft das auf und gibt es an die Simulation weiter.
func compute_sim_input(delta: float, frozen: bool) -> int:
	if frozen or football == null:
		return 0

	kick_timer = maxf(0.0, kick_timer - delta)

	_reaction_timer -= delta
	if _reaction_timer <= 0.0:
		_reaction_timer = reaction_time + randf() * reaction_time_jitter
		_update_decision()

	var kick_power_milli: int = 0
	var attack_dir: float = signf(target_goal_x - own_goal_x)
	var to_ball: Vector2 = football.global_position - global_position
	var dist: float = to_ball.length()
	var in_range: bool = dist <= radius + football.radius + kick_range

	if in_range:
		_ball_in_range_timer = maxf(0.0, _ball_in_range_timer) + delta
	else:
		_ball_in_range_timer = -1.0

	var required_delay: float = fast_ball_reaction_delay if football.sim_velocity.length() > fast_ball_speed_threshold else 0.0

	if kick_timer <= 0.0 and in_range and _ball_in_range_timer >= required_delay and not football.sim_frozen:
		var kick_dir: Vector2 = to_ball.normalized() if dist > 0.001 else Vector2(attack_dir, 0.0)
		var forward_ok: bool
		if _cached_is_pass:
			var to_aim: Vector2 = _cached_aim_pos - global_position
			forward_ok = to_aim.length() < 1.0 or kick_dir.dot(to_aim.normalized()) >= min_forward_kick_dot
		else:
			forward_ok = kick_dir.x * attack_dir >= min_forward_kick_dot
		if forward_ok:
			kick_power_milli = int(round((pass_power if _cached_is_pass else 1.0) * 1000.0))
			kick_timer = kick_cooldown

	var sx: int = 1 if _cached_direction.x > 0.38 else (-1 if _cached_direction.x < -0.38 else 0)
	var sy: int = 1 if _cached_direction.y > 0.38 else (-1 if _cached_direction.y < -0.38 else 0)
	return Sim.encode_input(Sim.dir_index_from_axes(sx, sy), false, false, false, kick_power_milli)

## Wird nur alle reaction_time (+Jitter) Sekunden neu berechnet, nicht jeden Physik-Tick -
## das gibt der KI eine menschlichere, weniger perfekte Reaktion. Entscheidet dabei auch,
## ob gerade ein Torschuss oder ein Pass zum Mitspieler das Ziel ist.
func _update_decision() -> void:
	var attack_dir: float = signf(target_goal_x - own_goal_x)
	var dist: float = (football.global_position - global_position).length()

	if not _is_lead_chaser(dist):
		_cached_is_pass = false
		var target_pos: Vector2 = _support_position()
		var to_target: Vector2 = target_pos - global_position
		_cached_direction = _snap_to_8_directions(to_target) if to_target.length() > 5.0 else Vector2.ZERO
		return

	var teammate: Node = _find_teammate()
	var dist_to_goal: float = absf(target_goal_x - football.global_position.x)
	_cached_is_pass = teammate != null and dist_to_goal > pass_preference_distance

	var approach_point: Vector2
	if _cached_is_pass:
		_cached_aim_pos = teammate.global_position
		approach_point = _pass_approach_point(_cached_aim_pos)
	else:
		approach_point = _shoot_approach_point(attack_dir)

	var to_approach: Vector2 = approach_point - global_position
	_cached_direction = _snap_to_8_directions(to_approach) if to_approach.length() > 1.0 else Vector2.ZERO

## Rundet eine beliebige Richtung auf die naechste der 8 WASD-Richtungen (45-Grad-Schritte).
## Der Mensch kann sich nur so bewegen (z.B. W+D fuer exakt 45 Grad schraeg) - die KI soll
## keinen unfairen Vorteil durch beliebige, perfekte Winkel zum Ball haben.
func _snap_to_8_directions(direction: Vector2) -> Vector2:
	if direction.length() < 0.001:
		return Vector2.ZERO
	var snapped_angle: float = round(direction.angle() / (PI / 4.0)) * (PI / 4.0)
	return Vector2(cos(snapped_angle), sin(snapped_angle))

## Zielpunkt leicht hinter dem Ball (aus Angriffsrichtung gesehen) fuer einen Torschuss, aber
## per Klammerung nie hinter der eigenen Torlinie - so muss die KI nie durch den Ball
## hindurchlaufen, um dorthin zu kommen.
func _shoot_approach_point(attack_dir: float) -> Vector2:
	var forward_ball: float = football.global_position.x * attack_dir
	var forward_own_goal: float = own_goal_x * attack_dir
	var forward_target: float = maxf(forward_ball - approach_offset, forward_own_goal + own_goal_safety_margin)
	return _apply_aim_error(Vector2(forward_target * attack_dir, football.global_position.y))

## Zielpunkt leicht hinter dem Ball, aus Sicht der Richtung zum anspielbaren Mitspieler.
func _pass_approach_point(teammate_pos: Vector2) -> Vector2:
	var to_teammate: Vector2 = teammate_pos - football.global_position
	var aim_dir: Vector2 = to_teammate.normalized() if to_teammate.length() > 1.0 else Vector2(signf(target_goal_x - own_goal_x), 0.0)
	return _apply_aim_error(football.global_position - aim_dir * approach_offset)

## Kleine zufaellige Streuung, damit die KI den Ball nicht pixelgenau kontrolliert.
func _apply_aim_error(point: Vector2) -> Vector2:
	return point + Vector2(randf_range(-aim_error, aim_error), randf_range(-aim_error, aim_error))

## Position fuer eine Einheit, die gerade NICHT die Balljagd uebernimmt. Ist das eigene Team
## am Ball (Ball naeher am Ziel- als am eigenen Tor), laeuft sie sich auf der freien Seite
## weiter vorne frei, statt untaetig danebenzustehen - das ist gleichzeitig die Anspielstation
## fuer einen Pass. Sonst faellt sie in Deckungsposition nahe dem eigenen Tor zurueck.
func _support_position() -> Vector2:
	var ball_pos: Vector2 = football.global_position
	var attacking: bool = absf(ball_pos.x - target_goal_x) < absf(ball_pos.x - own_goal_x)
	if attacking:
		var support_x: float = lerp(ball_pos.x, target_goal_x, support_advance)
		var side: float = -signf(ball_pos.y - field_center_y)
		if side == 0.0:
			side = 1.0
		var margin: float = radius * 2.0
		var support_y: float = clampf(field_center_y + side * support_spread, margin, field_height - margin)
		return Vector2(support_x, support_y)
	return Vector2(own_goal_x + (target_goal_x - own_goal_x) * 0.15, ball_pos.y)

## Erste andere Einheit im eigenen Team (Mensch oder KI, gleiches own_goal_x) - moegliches
## Passziel. Gibt es keine (z.B. 1v1), wird nie gepasst.
func _find_teammate() -> Node:
	for unit in get_tree().get_nodes_in_group("units"):
		if unit == self:
			continue
		if is_equal_approx(unit.own_goal_x, own_goal_x):
			return unit
	return null

## Nur die Einheit, die dem Ball im eigenen Team am naechsten ist (Mensch oder KI, erkannt
## ueber gleiches own_goal_x), jagt aktiv - alle anderen stellen sich frei bzw. sichern ab.
## Bei exaktem Gleichstand (z.B. symmetrischer Anstoss) entscheidet ein stabiler, aber
## willkuerlicher Tiebreak (instance_id) - sonst denken bei einem exakten Unentschieden
## BEIDE Einheiten, sie waeren die Naechste, und rennen gemeinsam los.
func _is_lead_chaser(my_dist: float) -> bool:
	for unit in get_tree().get_nodes_in_group("units"):
		if unit == self:
			continue
		if not is_equal_approx(unit.own_goal_x, own_goal_x):
			continue
		var other_dist: float = (football.global_position - unit.global_position).length()
		if other_dist < my_dist - 0.5:
			return false
		if is_equal_approx(other_dist, my_dist) and unit.get_instance_id() < get_instance_id():
			return false
	return true
