extends Node

## Online-Netcode (Node bleibt aus RPC-Gruenden "ServerBroadcast" in Main.tscn, gleicher Pfad auf
## Server und Client).
##
## Grundidee wie bei Haxball: Es werden NUR Eingaben verschickt. Jeder Rechner fuehrt dieselbe
## deterministische Simulation (scripts/sim/sim.gd) aus und kommt damit zum selben Ergebnis.
##
## SERVER (DEDICATED_SERVER)
##   - tickt die Simulation in Echtzeit (120/s) und legt fest, welche Eingabe in welchem Tick gilt.
##   - Clients schicken ihre Eingabe fuer einen bestimmten (kuenftigen) Tick. Kommt sie rechtzeitig,
##     gilt sie genau dort, sonst im naechsten Tick.
##   - schickt jeden Tick die verwendeten Eingaben aller Spieler (+ Befehle wie Einfrieren/Anstoss)
##     an alle Clients, ausserdem regelmaessig Pruefsumme und den "Vorlauf" jedes Spielers.
##
## CLIENT (ONLINE_CLIENT)
##   - die eigene Eingabe gilt nach nur INPUT_DELAY Ticks (~17 ms) - fuehlt sich sofort an.
##   - dafuer laeuft die Anzeige dem Server so weit voraus, dass diese Eingabe rechtzeitig dort
##     ankommt; was die anderen in dieser kurzen Zeit tun, wird vorhergesagt (sie druecken weiter
##     dieselbe Richtung) und bei Abweichung ab genau diesem Tick neu gerechnet (Rollback).
##     Kleine Korrekturen werden weich ausgeblendet.
##   - Pruefsummen-Abweichung (sollte nie passieren) -> kompletter Zustand vom Server.

const SEND_EVERY_TICKS: int = 1
const CHECK_EVERY_TICKS: int = 60
const STATUS_EVERY_TICKS: int = 30
const MARGIN_EVERY_TICKS: int = 6
## Eigene Eingabe gilt so viele Ticks nach dem Druecken (2 Ticks = 17 ms, kaum spuerbar). Je
## kleiner, desto weiter muss vorhergesagt werden.
const INPUT_DELAY: int = 2
## Gewuenschter Puffer (Ticks), mit dem die eigene Eingabe VOR ihrem Tick beim Server ankommt.
const MARGIN_TARGET: float = 3.0
## Weiter ohne Bestaetigung wird nicht gerechnet (z.B. bei Verbindungsaussetzer).
const MAX_UNCONFIRMED_TICKS: int = 60
## Weiches Ausblenden kleiner Korrekturen (pro Sekunde) und ab wann stattdessen gesprungen wird.
const SMOOTH_DECAY: float = 18.0
const SMOOTH_MAX: float = 160.0

## Befehle im Befehls-Feld jedes Tick-Vektors (letztes Element).
const CMD_RESET: int = 1
const CMD_UNITS_FREEZE: int = 2
const CMD_UNITS_UNFREEZE: int = 4
const CMD_BALL_FREEZE: int = 8
const CMD_BALL_UNFREEZE: int = 16
## Spieler hat verlassen (2v2, Team spielt weiter): Bit CMD_REMOVE_FIRST << Slot.
const CMD_REMOVE_FIRST: int = 32

const EVENT_BITS: int = Sim.IN_SHOOT | Sim.IN_TRAP | Sim.IN_DASH
## Gehaltene Zustaende (gelten weiter, bis sie sich aendern): Richtung + Ball halten mit
## Halte-Richtung zur Maus.
const STATE_BITS: int = Sim.IN_DIR_MASK | Sim.IN_HOLD | ((Sim.AIM_STEPS - 1) << Sim.IN_AIM_SHIFT)

const GOAL_EXPLOSION_SCENE: PackedScene = preload("res://scenes/GoalExplosion.tscn")

var _runner: Node = null
var _game_manager: Node = null
var _slots: int = 0
var _started: bool = false

## --- Server ---
var _server_tick: int = 0
var _sticky: PackedInt64Array = PackedInt64Array()
var _pending_ev: PackedInt64Array = PackedInt64Array()
var _pending_cmd: int = 0
var _future: Array = []          ## pro Slot: Tick -> Eingabe (rechtzeitig angekommen)
var _margins: PackedInt64Array = PackedInt64Array()
var _bundle: Array = []
var _bundle_first: int = 0

## --- Client ---
var _own_slot: int = -1
var _C: int = -1                 ## letzter vom Server bestaetigter Tick
var _present: int = -1           ## angezeigter (vorausgerechneter) Tick
var _states: Dictionary = {}     ## Tick -> Zustand NACH diesem Tick
var _pred: Dictionary = {}       ## Tick -> fuer die Vorhersage benutzter Eingabe-Vektor
var _conf: Dictionary = {}       ## Tick -> bestaetigter Eingabe-Vektor
var _local: Dictionary = {}      ## Tick -> eigene Eingabe
## Fruehester falsch vorhergesagter Tick seit dem letzten Frame (-1 = keiner). Alle Korrekturen
## eines Frames werden gesammelt und dann EINMAL neu gerechnet (spart viel Rechenzeit).
var _pending_rb: int = -1
var _last_conf_vec: PackedInt64Array = PackedInt64Array()
var _margin: float = MARGIN_TARGET  ## geglaetteter Vorlauf der eigenen Eingaben beim Server (Ticks)
var _clock_acc: float = 0.0
var _last_sent: int = -1
var _frame: int = 0
var _offsets: Array = []         ## weiche Korrektur pro Einheit + Ball (letzter Eintrag)
var _replay_frames: Array = []
var _goal_time: float = INF
var _skip_votes: Dictionary = {}   ## Server: Slot -> true (will die Wiederholung ueberspringen)
var _early_start: Array = []
var _left_slot: int = -1         ## wer das Match verlassen hat (fuer die Ergebnis-Anzeige)
var _server_alive_time: float = 0.0
var _gone_slots: Dictionary = {}  ## Server: Slots, die verlassen haben
var _finished_time: float = -1.0
## Statistik fuer die Browser-Konsole (alle 10 s).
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
	if _is_client() and _game_manager and _game_manager.hud and _game_manager.hud.has_method("set_side_names"):
		# Punktestand wie das Feld: links steht das Team mit dem linken Tor, rechts das mit dem
		# rechten - egal auf welcher Seite man selbst spielt.
		if MatchConfig.mode == "2v2":
			# Eigenes Team heisst "TEAM 1". Doppeltes Leerzeichen: in der Orbitron-Schrift ist ein
			# einzelnes kaum sichtbar.
			if _i_am_left():
				_game_manager.hud.set_side_names("TEAM  1", "TEAM  2")
			else:
				_game_manager.hud.set_side_names("TEAM  2", "TEAM  1")
		else:
			# 1v1: Name des linken und des rechten Spielers (KI-Ersatz heisst "AI").
			var names: Array = []
			for slot in [0, 1]:
				names.append("AI" if slot in MatchConfig.online_ai_slots else MatchConfig.online_name(slot))
			_game_manager.hud.set_side_names(str(names[0]).to_upper(), str(names[1]).to_upper())
		_game_manager.hud.set_score(0, 0)
	if _is_server():
		# Server: Hauptschleife begrenzen (sonst 100 % CPU), aber oft genug fuers Netz.
		Engine.max_fps = 240
		var auth: Node = get_tree().get_first_node_in_group("net_auth")
		if auth and not auth.slot_disconnected.is_connected(_on_slot_disconnected):
			auth.slot_disconnected.connect(_on_slot_disconnected)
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
	for s in range(sim.unit_count):
		if cmd & (CMD_REMOVE_FIRST << s):
			sim.remove_unit(s)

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

## Server: Spieler weg -> sein Team verliert. Sind alle weg, beendet sich der Match-Prozess.
## Im 2v2 spielt der Mitspieler alleine weiter (die Figur des Verlassenden verschwindet) - erst
## wenn ein ganzes Team weg ist, gewinnt das andere.
func _on_slot_disconnected(slot: int) -> void:
	var auth: Node = get_tree().get_first_node_in_group("net_auth")
	_gone_slots[slot] = true
	var team_left: bool = false
	for s in range(_slots):
		if s != slot and _team_of(s) == _team_of(slot) and auth and auth.peer_of_slot.has(s):
			team_left = true
	# Ist noch irgendein Mensch da? (KI-Plaetze zaehlen nicht.)
	if auth and auth.peer_of_slot.is_empty():
		team_left = false
	if team_left and _slots > 0:
		_sticky[slot] = 0
		_pending_ev[slot] = 0
		(_future[slot] as Dictionary).clear()
		queue_cmd(CMD_REMOVE_FIRST << slot)
		if _game_manager:
			_game_manager._net_event("player_gone", [slot])
	elif _game_manager and _game_manager.has_method("forfeit"):
		_game_manager.forfeit(slot, _team_of(slot) == 0)
	# Laeuft gerade eine Wiederholung, reichen evtl. jetzt die Stimmen der Uebrigen.
	_check_skip_votes()
	if auth == null or auth.peer_of_slot.is_empty():
		print("net: alle Spieler weg, Match-Server beendet sich")
		get_tree().create_timer(1.0).timeout.connect(get_tree().quit)

## Server: Aufraeumen, falls Spieler nie kommen oder nach Spielende einfach bleiben.
func _server_housekeeping(delta: float) -> void:
	_server_alive_time += delta
	if not _started and _server_alive_time > 60.0:
		print("net: Spieler sind nicht rechtzeitig gekommen, Match-Server beendet sich")
		get_tree().quit()
	if _game_manager and _game_manager.match_phase == "finished":
		if _finished_time < 0.0:
			_finished_time = _server_alive_time
		elif _server_alive_time - _finished_time > 120.0:
			print("net: Match seit 2 Minuten vorbei, Match-Server beendet sich")
			get_tree().quit()

func _server_physics() -> void:
	_server_housekeeping(1.0 / Sim.TICK_RATE)
	if not _started:
		var auth: Node = get_tree().get_first_node_in_group("net_auth")
		if auth == null or auth.peer_of_slot.size() + _gone_slots.size() + MatchConfig.online_ai_slots.size() < _slots:
			return
		_started = true
		rpc("s_start", _server_tick, _runner.sim.state)
		print("net: alle Spieler da, Match startet")
	var sim: Sim = _runner.sim
	_server_tick += 1
	var t: int = _server_tick
	var vec := PackedInt64Array()
	vec.resize(_slots + 1)
	var units_frozen: bool = sim.state[Sim.G_UNITS_FROZEN] != 0
	for s in range(_slots):
		if s in MatchConfig.online_ai_slots:
			# KI-Platz: Entscheidung der KI (nur hier auf dem Server).
			var ai: Node = _runner.units[s]
			vec[s] = ai.compute_sim_input(1.0 / Sim.TICK_RATE, units_frozen) if ai.has_method("compute_sim_input") else 0
			continue
		var fut: Dictionary = _future[s]
		if fut.has(t):
			var f: int = fut[t]
			fut.erase(t)
			_sticky[s] = f & STATE_BITS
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
		rpc("s_inputs", _bundle_first, _bundle)
		_bundle = []
	if t % MARGIN_EVERY_TICKS == 0:
		rpc("s_margins", _margins)
	if t % CHECK_EVERY_TICKS == 0:
		rpc("s_check", t, sim.checksum())
	if t % STATUS_EVERY_TICKS == 0 and _game_manager:
		rpc("s_status", _game_manager.score_player, _game_manager.score_ai, _game_manager.match_time_remaining, _game_manager.match_phase, _game_manager.overtime_elapsed)

## Client -> Server: Eingabe fuer Tick `tick`. Rechtzeitig -> gilt genau dort, sonst sofort.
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
	inp &= STATE_BITS | EVENT_BITS
	_margins[slot] = tick - _server_tick
	if tick > _server_tick:
		var fut: Dictionary = _future[slot]
		var prev: int = fut.get(tick, 0)
		fut[tick] = (inp & STATE_BITS) | ((prev | inp) & EVENT_BITS)
	else:
		_sticky[slot] = inp & STATE_BITS
		_pending_ev[slot] |= inp & EVENT_BITS

## Server: neue Wiederholung -> Stimmen zuruecksetzen.
func reset_skip_votes() -> void:
	_skip_votes.clear()

## Client: "Ueberspringen" gedrueckt -> Stimme an den Server.
func vote_skip() -> void:
	if _is_client():
		rpc_id(1, "c_skip_vote")

## Client -> Server: dieser Spieler will die Wiederholung ueberspringen. Erst wenn ALLE noch
## verbundenen Spieler gedrueckt haben, wird uebersprungen.
@rpc("any_peer", "reliable", "call_remote")
func c_skip_vote() -> void:
	if not _is_server() or _runner == null or _runner._replay_controller == null:
		return
	if not _runner._replay_controller.is_showing():
		return
	var auth: Node = get_tree().get_first_node_in_group("net_auth")
	if auth == null:
		return
	var slot: int = auth.slot_of_peer.get(multiplayer.get_remote_sender_id(), -1)
	if slot < 0:
		return
	_skip_votes[slot] = true
	_check_skip_votes()

func _check_skip_votes() -> void:
	var auth: Node = get_tree().get_first_node_in_group("net_auth")
	if auth == null or _runner == null or _runner._replay_controller == null:
		return
	if not _runner._replay_controller.is_showing():
		return
	var total: int = auth.peer_of_slot.size()
	var count: int = 0
	for s in auth.peer_of_slot.keys():
		if _skip_votes.has(s):
			count += 1
	if _game_manager:
		_game_manager._net_event("skip_votes", [count, total])
	if total > 0 and count >= total:
		var hud: Node = _game_manager.hud if _game_manager else null
		if hud:
			hud.replay_skip_requested.emit()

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
	_pending_rb = -1

func _client_physics(delta: float) -> void:
	_update_ping(delta)
	if not _started:
		return
	_frame += 1
	# Anzeige-Uhr: so weit voraus, dass die eigenen Eingaben knapp vor ihrem Tick beim Server sind.
	# Sanft nachstellen (Uhr laeuft hoechstens ein paar Prozent schneller/langsamer), nur bei
	# grossem Abstand (Start, Aussetzer) schnell.
	var err: float = MARGIN_TARGET - _margin
	var rate: float = 1.0
	if absf(err) > 10.0:
		rate = clampf(1.0 + err * 0.05, 0.5, 2.0)
	elif absf(err) > 1.5:
		rate = 1.0 + clampf(err * 0.015, -0.06, 0.06)
	_clock_acc += rate
	var steps: int = int(_clock_acc)
	_clock_acc -= steps
	_apply_pending_rollback()
	if _present - _C >= MAX_UNCONFIRMED_TICKS:
		steps = 0
	for _i in range(steps):
		_client_advance()
	if _frame % 1200 == 0:
		print("net: %d Korrekturen (Tiefe %.1f), Puffer %.1f, voraus %d, Ping %d ms" % [_stat_rb, float(_stat_depth) / maxi(1, _stat_rb), _margin, _present - _C, int(_rtt * 1000.0)])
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
	# Eigene Eingabe: gilt INPUT_DELAY Ticks spaeter, sofort an den Server (bei Aenderung,
	# Schuss/Annahme/Dash und regelmaessig, damit der Server den Vorlauf melden kann).
	var me: Node = _own_unit()
	if me and me.has_method("take_sim_input"):
		var own: int = me.take_sim_input()
		var at: int = t + INPUT_DELAY
		_local[at] = own
		if (own & STATE_BITS) != _last_sent or (own & EVENT_BITS) != 0 or at % MARGIN_EVERY_TICKS == 0:
			rpc_id(1, "c_input", at, own)
			_last_sent = own & STATE_BITS
	var vec: PackedInt64Array = _predicted_vec(t)
	apply_cmd(sim, vec[_slots])
	sim.step(vec.slice(0, _slots))
	_present = t
	_states[t] = sim.state.duplicate()
	_pred[t] = vec

## Eingaben fuer einen Tick: bestaetigt, falls schon bekannt - sonst die eigene wie gedrueckt und
## die anderen wie zuletzt bestaetigt (nur Richtung - Schuss usw. wird nicht wiederholt), kein Befehl.
func _predicted_vec(t: int) -> PackedInt64Array:
	if _conf.has(t):
		return _conf[t]
	var vec := PackedInt64Array()
	vec.resize(_slots + 1)
	for s in range(_slots):
		if s == _own_slot and _local.has(t):
			vec[s] = _local[t]
		else:
			# KI-Plaetze: nur Richtung (in den hoeheren Bits steht dort die Schussstaerke).
			vec[s] = _last_conf_vec[s] & (Sim.IN_DIR_MASK if s in MatchConfig.online_ai_slots else STATE_BITS)
	vec[_slots] = 0
	return vec

## Server -> Client: tatsaechlich verwendete Eingaben ab first_tick (ein Vektor pro Tick).
@rpc("authority", "reliable", "call_remote")
func s_inputs(first_tick: int, vecs: Array) -> void:
	if not _is_client() or not _started:
		return
	var last_tick: int = first_tick + vecs.size() - 1
	if last_tick <= _C:
		return
	var mismatch: int = -1
	for i in range(vecs.size()):
		var t: int = first_tick + i
		if t <= _C:
			continue
		var vec: PackedInt64Array = vecs[i]
		_conf[t] = vec
		_last_conf_vec = vec
		# Nur schon angezeigte Ticks koennen falsch vorhergesagt sein.
		if mismatch < 0 and t <= _present and _pred.get(t) != vec:
			mismatch = t
	if mismatch >= 0 and (_pending_rb < 0 or mismatch < _pending_rb):
		_pending_rb = mismatch
	_C = last_tick

## Gesammelte Korrekturen anwenden (einmal pro Frame), danach alte Daten wegraeumen.
func _apply_pending_rollback() -> void:
	if _pending_rb >= 0:
		var m: int = _pending_rb
		_pending_rb = -1
		_rollback(m, _present)
	if _C > _present + 12:
		# Weit zurueckgefallen (z.B. Tab war im Hintergrund): direkt aufholen.
		_rollback(_present + 1, _C)
	# Alte Daten wegraeumen (bestaetigt UND schon gerechnet = nie wieder gebraucht).
	var keep_from: int = mini(_C, _present)
	for d in [_pred, _conf, _local]:
		for k in d.keys():
			if k < keep_from:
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
	# Kleine Korrektur weich ausblenden.
	var after: Array = _sim_positions()
	for i in range(_offsets.size()):
		if teleport:
			_offsets[i] = Vector2.ZERO
			continue
		# before enthaelt die bisherige Korrektur schon -> neue Korrektur = Differenz (nicht addieren).
		var off: Vector2 = before[i] - after[i]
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
	var replaying: bool = _runner._replay_controller and _runner._replay_controller.is_showing()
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
	# Erst ausstehende Korrekturen rechnen, sonst wird ein veralteter Zustand verglichen.
	_apply_pending_rollback()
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
	_local = keep_local
	if to > tick:
		_rollback(tick + 1, to)

## Server -> Client: wie viele Ticks vor ihrem Tick die Eingaben jedes Spielers ankommen.
@rpc("authority", "unreliable", "call_remote")
func s_margins(margins: PackedInt64Array) -> void:
	if not _is_client() or not _started or _own_slot < 0 or _own_slot >= margins.size():
		return
	_margin = lerpf(_margin, float(margins[_own_slot]), 0.1)

@rpc("authority", "unreliable", "call_remote")
func s_status(score_player: int, score_ai: int, time_remaining: float, phase: String, overtime_elapsed: float) -> void:
	if not _is_client() or _game_manager == null:
		return
	_game_manager.score_player = score_player
	_game_manager.score_ai = score_ai
	_game_manager.match_phase = phase
	var hud: Node = _game_manager.hud
	if hud:
		# Links = linkes Team (wie auf dem Feld). Der Server zaehlt score_player fuer links.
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
			# Tor-Moment merken; die Frames werden erst beim Start der Wiederholung genommen
			# (mit dem Nachlauf nach dem Tor).
			var recorder: Node = get_node_or_null("../ReplayRecorder")
			_goal_time = recorder.current_time() if recorder else INF
		"replay_start":
			var rec: Node = get_node_or_null("../ReplayRecorder")
			if rec and _game_manager and _goal_time < INF:
				_replay_frames = rec.get_frames_between(_goal_time - _game_manager.replay_duration, _goal_time + _game_manager.replay_after_goal)
			if _game_manager and _replay_frames.size() >= 2:
				_game_manager.play_replay(_replay_frames, _goal_time)
			elif hud:
				hud.show_recording_badge()
		"replay_end":
			# Ohne eigene Aufzeichnung lief keine Wiedergabe - dann Rahmen/REC hier ausblenden.
			var rc_end: Node = _runner._replay_controller
			if hud and not (rc_end and rc_end.is_showing()):
				hud.hide_recording_badge()
		"countdown":
			# Countdown laeuft schon -> eigene Wiederholung (falls noch zu sehen) beenden.
			var rc: Node = _runner._replay_controller
			if rc and rc.is_showing() and hud:
				hud.replay_skip_requested.emit()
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
		"skip_votes":
			if hud and hud.has_method("set_skip_votes"):
				hud.set_skip_votes(args[0], args[1])
		"player_left":
			_left_slot = args[0]
		"player_gone":
			# 2v2: einer ist weg, sein Mitspieler spielt alleine weiter.
			var gone: int = args[0]
			if hud and gone != MatchConfig.online_slot:
				var mate_gone: bool = _team_of(gone) == _team_of(MatchConfig.online_slot)
				hud.show_banner("YOUR TEAMMATE LEFT" if mate_gone else "AN OPPONENT LEFT")
				get_tree().create_timer(2.5).timeout.connect(func() -> void:
					if hud.match_result_label.text.ends_with("LEFT"):
						hud.hide_banner())
		"result":
			var left_won: bool = args[0]
			if hud:
				var reason: String = ""
				if _left_slot >= 0 and _left_slot != MatchConfig.online_slot:
					var mate: bool = _team_of(_left_slot) == _team_of(MatchConfig.online_slot)
					reason = "YOUR TEAMMATE LEFT" if mate else "YOUR OPPONENT LEFT"
				hud.show_match_result(left_won, left_won == _i_am_left(), reason)

func _i_am_left() -> bool:
	return _team_of(MatchConfig.online_slot) == 0

func _team_of(slot: int) -> int:
	return 0 if slot < (2 if MatchConfig.mode == "2v2" else 1) else 1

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
