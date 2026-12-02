extends Node

## Online-Netcode nach Haxball-Art (Node bleibt aus RPC-Gruenden "ServerBroadcast" in Main.tscn,
## gleicher Pfad auf Server und Client).
##
## Grundidee: Es werden NUR Eingaben verschickt. Jeder Rechner fuehrt dieselbe deterministische
## Simulation (scripts/sim/sim.gd) aus und kommt damit zum selben Ergebnis.
##
## SERVER (DEDICATED_SERVER)
##   - tickt die Simulation in Echtzeit (120/s) und ist die Instanz, die festlegt, welche Eingabe
##     in welchem Tick gilt ("Eingabe-Zeitlinie").
##   - Clients schicken ihre Eingaben mit dem Tick, fuer den sie gedacht sind, etwas im Voraus.
##     Kommt eine rechtzeitig an, gilt sie exakt in diesem Tick; ist sie zu spaet, im naechsten.
##   - schickt alle 2 Ticks die tatsaechlich verwendeten Eingaben aller Spieler (+ Befehle wie
##     Einfrieren/Anstoss) an alle Clients, ausserdem regelmaessig eine Pruefsumme.
##
## CLIENT (ONLINE_CLIENT)
##   - laeuft dem Server ein paar Ticks voraus (damit die eigenen Eingaben rechtzeitig ankommen)
##     und SAGT die Eingaben der anderen VORAUS (= sie druecken weiter dieselben Tasten).
##   - eigene Figur reagiert dadurch sofort, ganz ohne Verzoegerung.
##   - kommt vom Server eine bestaetigte Eingabe, die anders ist als vorhergesagt, wird ab genau
##     diesem Tick neu gerechnet (Rollback). Sichtbare Spruenge werden weich ausgeblendet.
##   - Pruefsummen-Abweichung (sollte nie passieren) -> kompletter Zustand vom Server.

const SEND_EVERY_TICKS: int = 2
const HEARTBEAT_TICKS: int = 6
const CHECK_EVERY_TICKS: int = 60
const STATUS_EVERY_TICKS: int = 30
## Wie viele Ticks die eigene Eingabe idealerweise VOR dem Server ankommt (Puffer gegen Schwankungen).
const TARGET_MARGIN_MIN: int = 2
const TARGET_MARGIN_MAX: int = 7
## Weiter ohne Bestaetigung voraus wird nicht gerechnet (z.B. bei Verbindungsaussetzer).
const MAX_UNCONFIRMED_TICKS: int = 60
## Weiches Ausblenden von Rollback-Spruengen (pro Sekunde) und ab wann stattdessen gesprungen wird.
const SMOOTH_DECAY: float = 14.0
const SMOOTH_MAX: float = 250.0

## Befehle im Befehls-Feld jedes Tick-Vektors (letztes Element).
const CMD_RESET: int = 1
const CMD_UNITS_FREEZE: int = 2
const CMD_UNITS_UNFREEZE: int = 4
const CMD_BALL_FREEZE: int = 8
const CMD_BALL_UNFREEZE: int = 16

const EVENT_BITS: int = Sim.IN_SHOOT | Sim.IN_TRAP | Sim.IN_DASH

const GOAL_EXPLOSION_SCENE: PackedScene = preload("res://scenes/GoalExplosion.tscn")

var _runner: Node = null
var _game_manager: Node = null
var _slots: int = 0
var _started: bool = false

## --- Server ---
var _server_tick: int = 0
var _sticky: PackedInt64Array = PackedInt64Array()
var _pending_ev: PackedInt64Array = PackedInt64Array()
var _future: Array = []
var _margins: PackedInt64Array = PackedInt64Array()
var _pending_cmd: int = 0
var _bundle: Array = []
var _bundle_first: int = 0

## --- Client ---
var _own_slot: int = -1
var _C: int = -1                 ## letzter vom Server bestaetigter Tick
var _present: int = -1           ## eigener (vorausgerechneter) Tick
var _states: Dictionary = {}     ## Tick -> Zustand NACH diesem Tick
var _pred: Dictionary = {}       ## Tick -> fuer die Vorhersage benutzter Eingabe-Vektor
var _conf: Dictionary = {}       ## Tick -> bestaetigter Eingabe-Vektor (fuer Neuberechnung)
var _local: Dictionary = {}      ## Tick -> eigene Eingabe
var _last_conf_vec: PackedInt64Array = PackedInt64Array()
var _margin: int = 4
var _last_sent: int = -1
var _frame: int = 0
var _offsets: Array = []         ## weiche Korrektur pro Einheit + Ball (letzter Eintrag)
var _replay_frames: Array = []
var _early_start: Array = []
## Statistik fuer die Browser-Konsole (alle 10 s): Anzahl Neuberechnungen, Tiefe, Vorlauf.
var _stat_rb: int = 0
var _stat_depth: int = 0

## Ping (Hin+Zurueck, Sekunden) + Anzeige
var _rtt: float = 0.08
var _ping_timer: float = 0.0
var _ping_label: Label = null

func _ready() -> void:
	add_to_group("server_broadcast")
	_lookup.call_deferred()

func _lookup() -> void:
	_runner = get_node_or_null("../SimRunner")
	_game_manager = get_node_or_null("../GameManager")

func _is_server() -> bool:
	return MatchConfig.session_kind == MatchConfig.SessionKind.DEDICATED_SERVER

func _is_client() -> bool:
	return MatchConfig.session_kind == MatchConfig.SessionKind.ONLINE_CLIENT

## Von match_setup.gd, sobald die Simulation mit allen Slots aufgebaut ist.
func on_sim_ready(slot_count: int, own_slot: int) -> void:
	_lookup()
	_slots = slot_count
	_own_slot = own_slot
	_sticky.resize(_slots)
	_sticky.fill(0)
	_pending_ev.resize(_slots)
	_pending_ev.fill(0)
	_margins.resize(_slots)
	_margins.fill(0)
	_future = []
	for i in range(_slots):
		_future.append({})
	_last_conf_vec.resize(_slots + 1)
	_last_conf_vec.fill(0)
	_offsets = []
	for i in range(_slots + 1):
		_offsets.append(Vector2.ZERO)
	# Startsignal kam schon an, bevor die Szene fertig war -> jetzt anwenden.
	if _early_start.size() == 2:
		s_start(_early_start[0], _early_start[1])
		_early_start = []

static func apply_cmd(sim: Sim, cmd: int) -> void:
	if cmd == 0:
		return
	if cmd & CMD_RESET:
		sim.reset_positions()
	if cmd & CMD_UNITS_FREEZE:
		sim.set_units_frozen(true)
	if cmd & CMD_UNITS_UNFREEZE:
		sim.set_units_frozen(false)
	if cmd & CMD_BALL_FREEZE:
		sim.set_ball_frozen(true)
	if cmd & CMD_BALL_UNFREEZE:
		sim.set_ball_frozen(false)

func _physics_process(delta: float) -> void:
	if _runner == null or _runner.sim == null or _slots == 0:
		return
	if _is_server():
		_server_physics()
	elif _is_client():
		_client_physics(delta)

## =============================== SERVER ======================================================

## Vom SimRunner (game_manager.gd ruft freeze_all/reset_round): gilt ab dem naechsten Tick fuer alle.
func queue_cmd(cmd: int) -> void:
	_pending_cmd |= cmd

func _server_physics() -> void:
	if not _started:
		var auth: Node = get_tree().get_first_node_in_group("net_auth")
		if auth == null or auth.peer_of_slot.size() < _slots:
			return
		_started = true
		rpc("s_start", _server_tick, _runner.sim.state)
		print("net: alle Spieler da, Match startet")
	var sim: Sim = _runner.sim
	_server_tick += 1
	var t: int = _server_tick
	var vec := PackedInt64Array()
	vec.resize(_slots + 1)
	for s in range(_slots):
		var fut: Dictionary = _future[s]
		if fut.has(t):
			var f: int = fut[t]
			fut.erase(t)
			_sticky[s] = f & Sim.IN_DIR_MASK
			_pending_ev[s] |= f & EVENT_BITS
		vec[s] = _sticky[s] | _pending_ev[s]
		_pending_ev[s] = 0
	vec[_slots] = _pending_cmd
	_pending_cmd = 0
	apply_cmd(sim, vec[_slots])
	sim.step(vec.slice(0, _slots))
	_runner.handle_events(sim.events)
	_runner.sync_views()
	if _bundle.is_empty():
		_bundle_first = t
	_bundle.append(vec)
	if _bundle.size() >= SEND_EVERY_TICKS:
		rpc("s_inputs", _bundle_first, _bundle, _margins)
		_bundle = []
	if t % CHECK_EVERY_TICKS == 0:
		rpc("s_check", t, sim.checksum())
	if t % STATUS_EVERY_TICKS == 0 and _game_manager:
		rpc("s_status", _game_manager.score_player, _game_manager.score_ai, _game_manager.match_time_remaining, _game_manager.match_phase, _game_manager.overtime_elapsed)

## Client -> Server: Eingabe fuer einen (zukuenftigen) Tick.
@rpc("any_peer", "reliable", "call_remote")
func c_input(tick: int, inp: int) -> void:
	if not _is_server() or _slots == 0:
		return
	var auth: Node = get_tree().get_first_node_in_group("net_auth")
	if auth == null:
		return
	var slot: int = auth.slot_of_peer.get(multiplayer.get_remote_sender_id(), -1)
	if slot < 0 or slot >= _slots:
		return
	inp &= Sim.IN_DIR_MASK | EVENT_BITS
	_margins[slot] = tick - _server_tick
	if tick > _server_tick:
		var fut: Dictionary = _future[slot]
		# Mehrere Nachrichten fuer denselben Tick: letzte Richtung, alle Aktionen.
		var prev: int = fut.get(tick, 0)
		fut[tick] = (inp & Sim.IN_DIR_MASK) | ((prev | inp) & EVENT_BITS)
	else:
		# Zu spaet: gilt ab dem naechsten Server-Tick (Client wird per Rollback korrigiert).
		_sticky[slot] = inp & Sim.IN_DIR_MASK
		_pending_ev[slot] |= inp & EVENT_BITS

## Client -> Server: Pruefsumme passte nicht, bitte kompletten Zustand.
@rpc("any_peer", "reliable", "call_remote")
func c_need_state() -> void:
	if not _is_server():
		return
	print("net: Client braucht vollen Zustand (Pruefsumme abweichend)")
	rpc_id(multiplayer.get_remote_sender_id(), "s_state", _server_tick, _runner.sim.state)

## =============================== CLIENT ======================================================

@rpc("authority", "reliable", "call_remote")
func s_start(tick: int, state: PackedInt64Array) -> void:
	if not _is_client():
		return
	if _runner == null or _runner.sim == null or _slots == 0:
		_early_start = [tick, state]
		return
	_reset_timeline(tick, state)
	_started = true

func _reset_timeline(tick: int, state: PackedInt64Array) -> void:
	_runner.sim.state = state.duplicate()
	_C = tick
	_present = tick
	_states = {tick: state.duplicate()}
	_pred = {}
	_conf = {}
	_local = {}

func _client_physics(delta: float) -> void:
	_update_ping(delta)
	if not _started:
		return
	_frame += 1
	var steps: int = 1
	# Uhr-Abgleich ueber den vom Server gemeldeten Vorlauf der eigenen Eingaben.
	if _margin < TARGET_MARGIN_MIN - 8:
		steps = 2
	elif _margin < TARGET_MARGIN_MIN:
		steps = 2 if _frame % 3 == 0 else 1
	elif _margin > TARGET_MARGIN_MAX:
		steps = 0 if _frame % 3 == 0 else 1
	if _present - _C >= MAX_UNCONFIRMED_TICKS:
		steps = 0
	for _i in range(steps):
		_client_advance()
	if _frame % 1200 == 0:
		print("net: %d Neuberechnungen (Tiefe %.1f), Vorlauf %d, voraus %d, Ping %d ms" % [_stat_rb, float(_stat_depth) / maxi(1, _stat_rb), _margin, _present - _C, int(_rtt * 1000.0)])
		_stat_rb = 0
		_stat_depth = 0
	_sync_visuals(delta)

func _own_unit() -> Node:
	if _runner == null or _own_slot < 0 or _own_slot >= _runner.units.size():
		return null
	return _runner.units[_own_slot]

func _client_advance() -> void:
	var sim: Sim = _runner.sim
	var t: int = _present + 1
	var own: int = 0
	var me: Node = _own_unit()
	if me and me.has_method("take_sim_input"):
		own = me.take_sim_input()
	_local[t] = own
	var vec: PackedInt64Array = _predicted_vec(t)
	apply_cmd(sim, vec[_slots])
	sim.step(vec.slice(0, _slots))
	_present = t
	_states[t] = sim.state.duplicate()
	_pred[t] = vec
	if own != _last_sent or (own & EVENT_BITS) != 0 or t % HEARTBEAT_TICKS == 0:
		rpc_id(1, "c_input", t, own)
		_last_sent = own & Sim.IN_DIR_MASK

## Eingaben fuer einen noch nicht bestaetigten Tick: eigene wie gedrueckt, andere wie zuletzt
## bestaetigt (nur Richtung - Aktionen wie Schuss werden nicht wiederholt), kein Befehl.
func _predicted_vec(t: int) -> PackedInt64Array:
	if _conf.has(t):
		return _conf[t]
	var vec := PackedInt64Array()
	vec.resize(_slots + 1)
	for s in range(_slots):
		if s == _own_slot:
			vec[s] = _local.get(t, 0)
		else:
			vec[s] = _last_conf_vec[s] & Sim.IN_DIR_MASK
	vec[_slots] = 0
	return vec

## Server -> Client: tatsaechlich verwendete Eingaben ab first_tick (ein Vektor pro Tick).
@rpc("authority", "reliable", "call_remote")
func s_inputs(first_tick: int, vecs: Array, margins: PackedInt64Array) -> void:
	if not _is_client() or not _started:
		return
	if _own_slot >= 0 and _own_slot < margins.size():
		_margin = margins[_own_slot]
	var mismatch: int = -1
	var last_tick: int = first_tick + vecs.size() - 1
	for i in range(vecs.size()):
		var t: int = first_tick + i
		if t <= _C:
			continue
		var vec: PackedInt64Array = vecs[i]
		_conf[t] = vec
		_last_conf_vec = vec
		if mismatch < 0 and (t > _present or _pred.get(t) != vec):
			mismatch = t
	if last_tick <= _C:
		return
	if mismatch >= 0:
		_rollback(mismatch, maxi(last_tick, _present))
	_C = last_tick
	# Alte Daten wegraeumen (bestaetigt = nie wieder gebraucht).
	for d in [_pred, _conf, _local]:
		for k in d.keys():
			if k < _C:
				d.erase(k)
	for k in _states.keys():
		if k < _C - 2 * CHECK_EVERY_TICKS:
			_states.erase(k)

## Ab Tick m neu rechnen bis Tick to (inklusive).
func _rollback(m: int, to: int) -> void:
	var sim: Sim = _runner.sim
	var before: Array = _display_positions()
	var base: Variant = _states.get(m - 1)
	if base == null:
		return
	sim.state = (base as PackedInt64Array).duplicate()
	var teleport: bool = false
	for t in range(m, to + 1):
		var vec: PackedInt64Array = _predicted_vec(t)
		if vec[_slots] & CMD_RESET:
			teleport = true
		apply_cmd(sim, vec[_slots])
		sim.step(vec.slice(0, _slots))
		_states[t] = sim.state.duplicate()
		_pred[t] = vec
	_present = to
	_stat_rb += 1
	_stat_depth += to - m + 1
	# Sichtbaren Sprung weich ausblenden.
	var after: Array = _sim_positions()
	for i in range(_offsets.size()):
		if teleport:
			_offsets[i] = Vector2.ZERO
			continue
		var off: Vector2 = _offsets[i] + (before[i] - after[i])
		_offsets[i] = off if off.length() < SMOOTH_MAX else Vector2.ZERO

func _sim_positions() -> Array:
	var sim: Sim = _runner.sim
	var out: Array = []
	for i in range(_slots):
		out.append(sim.unit_pos(i))
	out.append(sim.ball_pos())
	return out

func _display_positions() -> Array:
	var cur: Array = _sim_positions()
	for i in range(cur.size()):
		cur[i] += _offsets[i]
	return cur

## Anzeige = Simulation + abklingende Korrektur.
func _sync_visuals(delta: float) -> void:
	_runner.sync_views()
	var replaying: bool = _runner._replay_controller and _runner._replay_controller.get("_playing")
	var k: float = exp(-SMOOTH_DECAY * delta)
	for i in range(_offsets.size()):
		_offsets[i] = _offsets[i] * k
		if replaying:
			continue
		var node: Node = _runner.units[i] if i < _slots else _runner.football
		node.global_position += _offsets[i]

## Server -> Client: Pruefsumme des Server-Zustands nach Tick t.
@rpc("authority", "reliable", "call_remote")
func s_check(t: int, checksum: int) -> void:
	if not _is_client() or not _started:
		return
	var st: Variant = _states.get(t)
	if st == null or t > _C:
		return
	var tmp := Sim.new()
	tmp.state = st
	if tmp.checksum() != checksum:
		push_warning("net: ABWEICHUNG bei Tick %d - hole vollen Zustand" % t)
		print("DESYNC tick ", t)
		rpc_id(1, "c_need_state")

@rpc("authority", "reliable", "call_remote")
func s_state(tick: int, state: PackedInt64Array) -> void:
	if not _is_client():
		return
	var to: int = maxi(_present, tick)
	var keep_local: Dictionary = _local
	_reset_timeline(tick, state)
	for k in keep_local.keys():
		if k > tick:
			_local[k] = keep_local[k]
	if to > tick:
		_rollback(tick + 1, to)

@rpc("authority", "unreliable", "call_remote")
func s_status(score_player: int, score_ai: int, time_remaining: float, phase: String, overtime_elapsed: float) -> void:
	if not _is_client() or _game_manager == null:
		return
	_game_manager.score_player = score_player
	_game_manager.score_ai = score_ai
	_game_manager.match_phase = phase
	var hud: Node = _game_manager.hud
	if hud:
		hud.set_score(score_player, score_ai)
		if phase == "overtime":
			hud.set_match_overtime_elapsed(overtime_elapsed)
		else:
			hud.set_match_time(time_remaining)

## =============================== Ereignisse (beide Richtungen) =============================

## Server -> Clients: sichtbare Ereignisse (Explosion, Wiederholung, Countdown, Banner, Ergebnis).
@rpc("authority", "reliable", "call_remote")
func net_event(event_name: String, args: Array) -> void:
	if not _is_client():
		return
	var hud: Node = _game_manager.hud if _game_manager else null
	match event_name:
		"goal_fx":
			var explosion := GOAL_EXPLOSION_SCENE.instantiate()
			explosion.position = args[0]
			_runner.football.get_parent().add_child(explosion)
			# Wiederholung spielt jeder Client aus seiner eigenen Aufzeichnung ab.
			var recorder: Node = get_node_or_null("../ReplayRecorder")
			if recorder and _game_manager:
				_replay_frames = recorder.get_recent_frames(_game_manager.replay_duration)
		"replay_start":
			if _game_manager and _replay_frames.size() >= 2:
				_game_manager.play_replay(_replay_frames)
			elif hud:
				hud.show_recording_badge()
		"replay_end":
			pass
		"countdown":
			var rc: Node = _runner._replay_controller
			if rc and rc.get("_playing"):
				rc.skip()
			if hud:
				hud.show_countdown(args[0])
		"countdown_end":
			if hud:
				hud.hide_countdown()
		"banner":
			if hud:
				hud.show_banner(args[0])
		"hide_banner":
			if hud:
				hud.hide_banner()
		"result":
			var left_won: bool = args[0]
			var i_am_left: bool = MatchConfig.online_slot < (2 if MatchConfig.mode == "2v2" else 1)
			if hud:
				hud.show_match_result(left_won == i_am_left)

## =============================== Ping ========================================================

func _update_ping(delta: float) -> void:
	_ping_timer -= delta
	if _ping_timer <= 0.0:
		_ping_timer = 0.5
		rpc_id(1, "net_ping", Time.get_ticks_msec())

@rpc("any_peer", "unreliable", "call_remote")
func net_ping(client_time_ms: int) -> void:
	if not _is_server():
		return
	rpc_id(multiplayer.get_remote_sender_id(), "net_pong", client_time_ms)

@rpc("authority", "unreliable", "call_remote")
func net_pong(client_time_ms: int) -> void:
	if not _is_client():
		return
	var sample: float = (Time.get_ticks_msec() - client_time_ms) / 1000.0
	_rtt = lerpf(_rtt, sample, 0.3)
	if _ping_label == null:
		var layer := CanvasLayer.new()
		layer.layer = 50
		add_child(layer)
		_ping_label = Label.new()
		_ping_label.position = Vector2(12, 8)
		_ping_label.add_theme_font_size_override("font_size", 14)
		_ping_label.modulate = Color(1, 1, 1, 0.6)
		layer.add_child(_ping_label)
	_ping_label.text = "Ping: %d ms" % int(round(_rtt * 1000.0))
