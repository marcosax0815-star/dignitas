extends Node

## Betreibt die deterministische Simulation (sim.gd) waehrend eines Matches und verbindet sie
## mit der Szene:
##   - sammelt pro Tick die Eingaben (Mensch: Tastatur/Maus, KI: compute_sim_input())
##   - rechnet den Tick (120/s, gleiche Rate wie Godots Physik)
##   - schreibt Positionen/Geschwindigkeiten zurueck auf die Anzeige-Nodes (Spieler, KI, Ball)
##   - meldet Ereignisse weiter (Tor -> goal.gd, Schuss -> Paraden-Statistik)
##
## Offline (inkl. Showcase) laeuft alles hier. Online uebernimmt net_session.gd das Takten
## (Rollback, Eingaben anderer Spieler) und nutzt dieselben Hilfsfunktionen.

## Online-Server: Einfrieren/Anstoss nicht sofort, sondern als Befehl im naechsten Tick, damit alle
## Clients ihn im selben Tick anwenden (Werte = server_broadcast.gd CMD_*).
const CMD_FREEZE: int = 2 | 8
const CMD_UNFREEZE: int = 4 | 16

var sim: Sim = null
## Anzeige-Nodes in Simulations-Reihenfolge (Index = Sim-Einheit).
var units: Array = []
var football: Football = null
var running: bool = false

var _replay_controller: Node = null
var _left_goal: Node = null
var _right_goal: Node = null
var _last_touch_tick_seen: int = -1
var _last_visible: int = -1

func _ready() -> void:
	add_to_group("sim_runner")
	football = get_tree().get_first_node_in_group("football") as Football
	_replay_controller = get_node_or_null("../ReplayController")
	_left_goal = get_node_or_null("../LeftGoal")
	_right_goal = get_node_or_null("../RightGoal")

## Baut die Simulation aus den aktuell platzierten Einheiten (Positionen schon skaliert).
func build(unit_nodes: Array, arena_scale: float) -> void:
	units = unit_nodes
	var defs: Array = []
	for i in range(units.size()):
		var u: Node = units[i]
		u.sim_index = i
		defs.append({
			x = u.global_position.x, y = u.global_position.y,
			human = u.has_method("take_sim_input"),
			start_speed = u.start_speed, max_speed = u.max_speed,
			acceleration = u.acceleration, stop_deceleration = u.stop_deceleration,
		})
	sim = Sim.new()
	sim.setup(arena_scale, defs, football.global_position.x, football.global_position.y)
	_last_touch_tick_seen = -1
	_last_visible = -1
	sync_views()

## Offline/Showcase: Simulation aufbauen und sofort laufen lassen.
func start_offline(unit_nodes: Array, arena_scale: float) -> void:
	build(unit_nodes, arena_scale)
	running = true

func _physics_process(delta: float) -> void:
	if not running or sim == null:
		return
	if MatchConfig.session_kind != MatchConfig.SessionKind.OFFLINE:
		return
	var frozen: bool = sim.state[Sim.G_UNITS_FROZEN] != 0
	var inputs: Array = []
	for u in units:
		if u.has_method("take_sim_input") and u.is_local_human:
			var inp: int = u.take_sim_input()
			inputs.append(0 if frozen else inp)
		elif u.has_method("compute_sim_input"):
			inputs.append(u.compute_sim_input(delta, frozen))
		else:
			inputs.append(0)
	sim.step(inputs)
	handle_events(sim.events)
	sync_views()

## Tor / Schuss aus dem letzten Tick an die Spiellogik weitergeben.
func handle_events(events: Array) -> void:
	_sync_touches()
	for ev in events:
		match ev[0]:
			"kick":
				_count_save(ev[1], Vector2(ev[2], ev[3]) / float(Sim.P))
			"goal":
				var goal: Node = _left_goal if ev[1] == 0 else _right_goal
				if goal and goal.has_method("_score"):
					football.sim_frozen = true
					goal._score(Vector2(ev[2], ev[3]) / float(Sim.P))

## Paraden-Statistik: lief der Ball VOR dem Schuss aufs eigene Tor des Schuetzen?
func _count_save(unit_index: int, ball_velocity_before: Vector2) -> void:
	if unit_index < 0 or unit_index >= units.size():
		return
	var unit: Node = units[unit_index]
	var current: Vector2 = football.sim_velocity
	football.sim_velocity = ball_velocity_before
	for g in get_tree().get_nodes_in_group("goals"):
		if is_equal_approx(g.global_position.x, unit.own_goal_x) and g.is_on_target():
			unit.stat_saves += 1
			break
	football.sim_velocity = current

## Letzte/vorletzte Ballberuehrung fuer Tor-/Vorlagen-Statistik uebernehmen.
func _sync_touches() -> void:
	var tick: int = sim.state[Sim.G_LAST_TOUCH_TICK]
	if tick == _last_touch_tick_seen:
		return
	_last_touch_tick_seen = tick
	var last: int = sim.state[Sim.G_LAST_TOUCHER]
	var prev: int = sim.state[Sim.G_PREV_TOUCHER]
	football.last_toucher = units[last] if last >= 0 and last < units.size() else null
	football.previous_toucher = units[prev] if prev >= 0 and prev < units.size() else null
	football.last_touch_time = float(tick) / Sim.TICK_RATE
	football.previous_touch_time = float(sim.state[Sim.G_PREV_TOUCH_TICK]) / Sim.TICK_RATE

## Positionen aus der Simulation auf die Anzeige-Nodes. Waehrend einer Wiederholung setzt
## replay_controller.gd die Positionen selbst - dann nichts ueberschreiben.
func sync_views() -> void:
	if sim == null:
		return
	football.sim_time = float(sim.tick()) / Sim.TICK_RATE
	football.sim_velocity = sim.ball_vel()
	football.sim_frozen = sim.state[Sim.G_BALL_FROZEN] != 0
	for i in range(units.size()):
		var u: Node = units[i]
		u.sim_velocity = sim.unit_vel(i)
		if "dash_cooldown_timer" in u:
			u.dash_cooldown_timer = sim.unit_dash_cooldown_seconds(i)
	if _replay_controller and _replay_controller.get("_playing"):
		return
	for i in range(units.size()):
		units[i].global_position = sim.unit_pos(i)
		var present: bool = not sim.is_unit_gone(i)
		if units[i].visible != present:
			units[i].visible = present
	football.global_position = sim.ball_pos()
	var vis: int = sim.state[Sim.G_BALL_VISIBLE]
	if vis != _last_visible:
		_last_visible = vis
		football.visible = vis != 0

## Von game_manager.gd: alles anhalten (Wiederholung/Countdown) bzw. weiterspielen.
func freeze_all(value: bool) -> void:
	if sim == null:
		return
	if _queue_online_cmd(CMD_FREEZE if value else CMD_UNFREEZE):
		return
	sim.set_units_frozen(value)
	sim.set_ball_frozen(value)
	football.sim_frozen = value

## Von game_manager.gd: Anstoss-Positionen.
func reset_round() -> void:
	if sim == null:
		return
	if _queue_online_cmd(1):
		return
	sim.reset_positions()
	_last_visible = -1
	sync_views()

## Online: Server reiht den Befehl ein (true), Client ignoriert (Server bestimmt), offline false.
func _queue_online_cmd(cmd: int) -> bool:
	match MatchConfig.session_kind:
		MatchConfig.SessionKind.DEDICATED_SERVER:
			var net: Node = get_node_or_null("../ServerBroadcast")
			if net:
				net.queue_cmd(cmd)
			return true
		MatchConfig.SessionKind.ONLINE_CLIENT:
			return true
	return false
