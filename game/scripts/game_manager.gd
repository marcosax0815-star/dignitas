extends Node

## Wie viele Sekunden Vergangenheit nach einem Tor als Wiederholung gezeigt werden.
@export var replay_duration: float = 5.0
## Wie lange nach einem Tor noch normal weitergespielt werden kann (nichts wird eingefroren),
## bevor die Wiederholung startet.
@export var post_goal_pause: float = 2.5
## Wie lange am Ende der Wiederholung (= Tor-Moment) noch die Explosion gezeigt wird, bevor
## es weitergeht.
@export var replay_end_hold: float = 0.4
## So viele Sekunden NACH dem Tor laeuft die Wiederholung noch weiter (Spieler bewegen sich
## weiter wie nach dem Torschuss, statt abrupt stehen zu bleiben). Muss <= post_goal_pause sein.
@export var replay_after_goal: float = 2.0
## Gesamtdauer eines Matches (4 Minuten). Bei Gleichstand nach Ablauf geht es in eine
## Sudden-Death-Verlaengerung (naechstes Tor entscheidet), sonst gewinnt, wer mehr Tore hat.
@export var match_duration: float = 240.0

const GOAL_EXPLOSION_SCENE: PackedScene = preload("res://scenes/GoalExplosion.tscn")

var score_player: int = 0
var score_ai: int = 0
var round_transitioning: bool = false
## "regulation" (normale Spielzeit laeuft), "overtime" (Sudden-Death, naechstes Tor gewinnt)
## oder "finished" (Match vorbei, keine weiteren Tore/Zeit-Updates mehr).
var match_phase: String = "regulation"
var match_time_remaining: float = 0.0
## Nur waehrend match_phase == "overtime" hochgezaehlt, fuer die "+m:ss"-Anzeige im HUD.
var overtime_elapsed: float = 0.0
## Wer zuletzt getroffen hat - in der Verlaengerung entscheidet genau dieses Tor sofort den
## Sieger, deshalb muss on_goal_scored() sich das merken, bevor die Wiederholung startet.
var _last_scoring_player: String = ""
## Instanzvariable statt lokaler Closure-Variable: GDScript-Lambdas erfassen lokale Werttypen
## (bool etc.) als Kopie, nicht als Referenz - eine lokale "skip_requested"-Variable, die die
## Lambda setzt, waere fuer die aeussere Funktion nie sichtbar gewesen.
var _replay_skip_requested: bool = false

@onready var football: Football = get_tree().get_first_node_in_group("football") as Football
@onready var hud: Node = get_node("../HUD")
@onready var replay_recorder: Node = get_node_or_null("../ReplayRecorder")
@onready var replay_controller: Node = get_node_or_null("../ReplayController")

func _ready() -> void:
	add_to_group("game_manager")
	match_time_remaining = match_duration
	_report_offline_start()
	call_deferred("update_hud")
	call_deferred("_refresh_match_time_display")
	if hud:
		hud.leave_game_requested.connect(_on_leave_game_requested)
		if hud.has_signal("play_again_requested"):
			hud.play_again_requested.connect(_on_play_again_requested)

## Die Spielzeit laeuft nur waehrend regulaerer, ungestoerter Spielzeit weiter - waehrend ein
## Tor-Wiederholung/Countdown laeuft (round_transitioning), bleibt sie stehen, damit ein Tor
## kurz vor Ablauf nicht mit dem Zeitablauf um die Auswertung race-konditioniert.
func _process(delta: float) -> void:
	# Online-Client: Zeit, Tore und Rundenablauf kommen komplett vom Server (server_broadcast.gd).
	if MatchConfig.session_kind == MatchConfig.SessionKind.ONLINE_CLIENT:
		return
	if round_transitioning or match_phase == "finished":
		return
	if match_phase == "regulation":
		match_time_remaining = maxf(0.0, match_time_remaining - delta)
		if hud and hud.has_method("set_match_time"):
			hud.set_match_time(match_time_remaining)
		if match_time_remaining <= 0.0:
			_on_regulation_time_up()
	elif match_phase == "overtime":
		overtime_elapsed += delta
		if hud and hud.has_method("set_match_overtime_elapsed"):
			hud.set_match_overtime_elapsed(overtime_elapsed)

func _refresh_match_time_display() -> void:
	if hud and hud.has_method("set_match_time"):
		hud.set_match_time(match_time_remaining)

## Bei Gleichstand: Sudden-Death-Verlaengerung starten (naechstes Tor gewinnt). Sonst steht der
## Sieger schon fest - Spielende sofort auswerten, ohne auf ein weiteres Tor zu warten.
func _on_regulation_time_up() -> void:
	round_transitioning = true
	freeze_all(true)
	if score_player == score_ai:
		_start_overtime()
	else:
		_finish_match(score_player > score_ai)

func _start_overtime() -> void:
	match_phase = "overtime"
	overtime_elapsed = 0.0
	# show_banner() statt show_countdown(): laengerer Text in der Dignitas-Schriftart (Orbitron),
	# show_countdown() ist nur fuer einzelne riesige Ziffern (3, 2, 1) gedacht und wuerde
	# "VERLÄNGERUNG!" ueber den Bildschirmrand hinaus schieben.
	if hud and hud.has_method("show_banner"):
		hud.show_banner("OVERTIME!")
	_net_event("banner", ["OVERTIME!"])
	await get_tree().create_timer(2.0).timeout
	if match_phase == "finished":
		return
	if hud and hud.has_method("hide_banner"):
		hud.hide_banner()
	_net_event("hide_banner")
	reset_round()
	await run_countdown()
	if match_phase == "finished":
		return
	freeze_all(false)
	round_transitioning = false

## Nur auf dem dedizierten Server: sichtbare Ereignisse (Explosion, Wiederholung, Countdown,
## Banner, Ergebnis) an alle Clients weitergeben - die sehen sonst nur die Positionen.
func _net_event(event_name: String, args: Array = []) -> void:
	if MatchConfig.session_kind != MatchConfig.SessionKind.DEDICATED_SERVER:
		return
	var broadcast: Node = get_node_or_null("../ServerBroadcast")
	if broadcast:
		broadcast.rpc("net_event", event_name, args)

# --- Rangliste fuer Offline-Spiele gegen die KI ---------------------------------------------
# Start und Ergebnis gehen an den Server; der zaehlt einen Sieg nur, wenn seit dem Start
# mindestens eine echte Spiellaenge vergangen ist. Verlassen = Niederlage.

var _offline_ticket: String = ""

func _is_ranked_offline() -> bool:
	return MatchConfig.session_kind == MatchConfig.SessionKind.OFFLINE and not MatchConfig.showcase

func _report_offline_start() -> void:
	if not _is_ranked_offline():
		return
	_offline_ticket = Crypto.new().generate_random_bytes(12).hex_encode()
	ResultReporter.send({"type": "offline_start", "player_uid": MatchConfig.player_uid,
		"name": MatchConfig.player_name, "mode": MatchConfig.mode, "ticket": _offline_ticket})

func _report_offline_result(won: bool) -> void:
	if not _is_ranked_offline() or _offline_ticket.is_empty():
		return
	ResultReporter.send({"type": "offline_result", "player_uid": MatchConfig.player_uid,
		"name": MatchConfig.player_name, "ticket": _offline_ticket, "won": won})
	_offline_ticket = ""

func _on_leave_game_requested() -> void:
	# Offline vor dem Ende verlassen = Niederlage (sonst koennte man vor jeder Niederlage aussteigen).
	if match_phase != "finished":
		_report_offline_result(false)
	# Online: Verbindung sauber trennen, damit der Server es sofort merkt (Gegner gewinnt).
	if MatchConfig.session_kind == MatchConfig.SessionKind.ONLINE_CLIENT and multiplayer.multiplayer_peer:
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null
	get_tree().change_scene_to_file("res://scenes/MainMenu.tscn")

## Siegerbildschirm "PLAY AGAIN": offline gleich nochmal dasselbe Match; nach einer Online-Suche
## direkt neu suchen; nach einem privaten Raum Revanche mit denselben Leuten (neuer Raum, den
## beide automatisch betreten).
func _on_play_again_requested() -> void:
	Analytics.event("Nochmal spielen", {"art": MatchConfig.last_entry, "modus": MatchConfig.mode})
	if MatchConfig.session_kind == MatchConfig.SessionKind.ONLINE_CLIENT and multiplayer.multiplayer_peer:
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null
	match MatchConfig.last_entry:
		"search":
			MatchConfig.menu_action = "search"
			get_tree().change_scene_to_file("res://scenes/MainMenu.tscn")
		"room":
			MatchConfig.menu_action = "rematch"
			get_tree().change_scene_to_file("res://scenes/MainMenu.tscn")
		_:
			MatchConfig.session_kind = MatchConfig.SessionKind.OFFLINE
			get_tree().change_scene_to_file("res://scenes/Main.tscn")

## Nur Server: ein Spieler hat das Match verlassen -> sein Team verliert sofort.
## Rangliste: wer verlassen hat (-1 = niemand) und seit wann das Match laeuft.
var _leaver_slot: int = -1
var _match_start_msec: int = Time.get_ticks_msec()

func forfeit(leaver_slot: int, leaver_team_is_left: bool) -> void:
	if match_phase == "finished":
		return
	_leaver_slot = leaver_slot
	round_transitioning = true
	freeze_all(true)
	if hud and hud.has_method("hide_countdown"):
		hud.hide_countdown()
	_net_event("countdown_end")
	_net_event("player_left", [leaver_slot])
	_finish_match(not leaver_team_is_left)

func on_goal_scored(scoring_player: String) -> void:
	if round_transitioning or match_phase == "finished":
		return
	round_transitioning = true
	_last_scoring_player = scoring_player

	if scoring_player == "player":
		score_player += 1
	else:
		score_ai += 1
	update_hud()
	start_round_reset()

func start_round_reset() -> void:
	# Tor-Moment merken; nach der Pause wird der Ausschnitt von replay_duration vor bis
	# replay_after_goal nach dem Tor genommen (die Spieler laufen in der Pause ja weiter).
	var goal_time: float = replay_recorder.current_time() if replay_recorder else 0.0

	if post_goal_pause > 0.0:
		await get_tree().create_timer(post_goal_pause).timeout

	var replay_frames: Array = []
	if replay_recorder:
		replay_frames = replay_recorder.get_frames_between(goal_time - replay_duration, goal_time + replay_after_goal)

	if match_phase == "finished":
		return
	freeze_all(true)
	await play_replay(replay_frames, goal_time)
	if match_phase == "finished":
		return

	# In der Verlaengerung entscheidet dieses (gerade gefeierte) Tor sofort das Match - kein
	# Ruecksetzen/Countdown mehr, es geht nicht weiter.
	if match_phase == "overtime":
		_finish_match(_last_scoring_player == "player")
		return

	reset_round()
	await run_countdown()
	if match_phase == "finished":
		return
	freeze_all(false)
	round_transitioning = false

## Einheiten bleiben eingefroren (freeze_all(true) wurde bereits vorher aufgerufen, siehe
## _on_regulation_time_up()/start_round_reset()) - das Match ist vorbei und laeuft nicht mehr
## automatisch weiter. Der Menü-Button im HUD bleibt unabhaengig davon bedienbar.
func _finish_match(player_won: bool) -> void:
	match_phase = "finished"
	if hud and hud.has_method("show_match_result"):
		hud.show_match_result(player_won)
	_net_event("result", [player_won])
	# Offline: man selbst spielt immer links.
	_report_offline_result(player_won)
	# Match-Server: Ergebnis an den Matchmaking-Server (Rangliste). player_won = linkes Team.
	if MatchConfig.session_kind == MatchConfig.SessionKind.DEDICATED_SERVER:
		var auth: Node = get_tree().get_first_node_in_group("net_auth")
		if auth and auth.has_method("send_to_matchmaking"):
			auth.send_to_matchmaking({"type": "match_result", "match_id": MatchConfig.dedicated_match_id,
				"left_won": player_won, "leaver_slot": _leaver_slot,
				"elapsed": (Time.get_ticks_msec() - _match_start_msec) / 1000.0})

## Spielt den beim Tor geschnappten Ausschnitt ab (Ball + Einheiten sind ueber
## freeze_all(true) bereits eingefroren, die Wiedergabe setzt nur ihre Positionen direkt).
## Ueberspringbar per Button unten links im HUD.
func play_replay(frames: Array, goal_time: float = INF) -> void:
	if replay_recorder == null or replay_controller == null or football == null:
		return
	if frames.size() < 2:
		return

	football.visible = true
	var units: Array = replay_recorder.get_current_units()
	replay_recorder.recording = false

	if hud and hud.has_method("show_replay_skip"):
		hud.show_replay_skip()
	if hud and hud.has_method("show_recording_badge"):
		hud.show_recording_badge()
	if hud and hud.has_method("hide_dash_indicator"):
		hud.hide_dash_indicator()
	_net_event("replay_start")
	var net: Node = get_node_or_null("../ServerBroadcast")
	if net and net.has_method("reset_skip_votes"):
		net.reset_skip_votes()
	_replay_skip_requested = false
	var on_skip := func() -> void:
		_replay_skip_requested = true
		replay_controller.skip()
	if hud:
		hud.replay_skip_requested.connect(on_skip, CONNECT_ONE_SHOT)

	# Beim Tor-Moment der Wiedergabe: Explosion, Ball weg - die Spieler laufen danach weiter.
	var on_goal := func() -> void: _spawn_replay_goal_effect()
	replay_controller.goal_reached.connect(on_goal, CONNECT_ONE_SHOT)
	replay_controller.play(frames, units, football, goal_time)
	await replay_controller.finished
	if replay_controller.goal_reached.is_connected(on_goal):
		replay_controller.goal_reached.disconnect(on_goal)

	# Kurz stehen lassen, dann geht es weiter. Ueberspringbar wie der Rest.
	if not _replay_skip_requested:
		var held: float = 0.0
		while held < replay_end_hold and not _replay_skip_requested:
			await get_tree().create_timer(0.1).timeout
			held += 0.1

	replay_controller.release()
	if hud:
		if hud.replay_skip_requested.is_connected(on_skip):
			hud.replay_skip_requested.disconnect(on_skip)
		if hud.has_method("hide_replay_skip"):
			hud.hide_replay_skip()
		if hud.has_method("hide_recording_badge"):
			hud.hide_recording_badge()
		if hud.has_method("show_dash_indicator"):
			hud.show_dash_indicator()
	_net_event("replay_end")
	replay_recorder.recording = true

## Zeigt in der Wiederholung beim Tor-Moment den Partikelausbruch an der aufgezeichneten
## Ball-Position (nur lokal - jeder Client spielt seine eigene Wiederholung).
func _spawn_replay_goal_effect() -> void:
	if football == null:
		return
	var explosion := GOAL_EXPLOSION_SCENE.instantiate()
	explosion.position = football.global_position
	football.get_parent().add_child(explosion)
	football.visible = false

func run_countdown() -> void:
	for i in [3, 2, 1]:
		if match_phase == "finished":
			return
		if hud and hud.has_method("show_countdown"):
			hud.show_countdown(str(i))
		_net_event("countdown", [str(i)])
		await get_tree().create_timer(1.0).timeout
	if match_phase == "finished":
		return
	if hud and hud.has_method("hide_countdown"):
		hud.hide_countdown()
	_net_event("countdown_end")

## Anstoss-Positionen und Einfrieren laufen ueber die Simulation (scripts/sim/sim_runner.gd).
func reset_round() -> void:
	var runner: Node = get_tree().get_first_node_in_group("sim_runner")
	if runner:
		runner.reset_round()

func freeze_all(value: bool) -> void:
	var runner: Node = get_tree().get_first_node_in_group("sim_runner")
	if runner:
		runner.freeze_all(value)

func update_hud() -> void:
	if hud and hud.has_method("set_score"):
		hud.set_score(score_player, score_ai)
