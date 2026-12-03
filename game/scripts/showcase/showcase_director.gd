extends Node

## Aufnahme-Regie fuer automatisch erzeugte TikTok-/YouTube-Shorts-Clips.
##
## Nur aktiv, wenn das Spiel mit "-- --showcase" gestartet wird (MatchConfig.showcase) -
## im normalen Spiel macht dieses Autoload gar nichts. Gedacht fuer den Start ueber
## Godots Movie Maker, z.B.:
##
##   godot --path <projekt> --write-movie raw.avi --fixed-fps 60 res://scenes/Main.tscn \
##         -- --showcase --mode=2v2 --seed=42 --duration=150 --fps=60 --events=/pfad/events.json
##
## Was es tut:
## - eigene Kamera fuer Hochformat (9:16), die dem Ball mit etwas Vorausschau folgt und
##   bei schnellen Baellen vor dem Tor bzw. beim Tor selbst dynamisch reinzoomt
## - HUD fuer Hochformat umbauen (Punktestand gross und unterhalb der TikTok-Kopfzeile,
##   Spieler-spezifisches wie Menue-Button/Dash-Anzeige ausblenden)
## - alle interessanten Momente (Schuesse, Tore, Paraden) mit Frame-Nummer als JSON
##   protokollieren - das Schnitt-Skript (shorts-pipeline/) sucht sich daraus die Highlights
## - das Spiel nach Matchende (oder --duration + Sicherheitspuffer) selbst beenden

## Ab welchem Geschwindigkeitssprung des Balls zwischen zwei Frames es als Schuss/Kick zaehlt.
const KICK_SPEED_JUMP: float = 450.0

var fps: int = 60
var duration: float = 150.0
var events_path: String = ""
var base_zoom: float = 0.95

var frame: int = 0
var events: Array = []

var _active: bool = false
var _scene: Node = null
var _gm: Node = null
var _hud: Node = null
var _ball: Football = null
var _cam: Camera2D = null
var _trail: Line2D = null
## Anzahl Frames, die die Ball-Spur lang ist (bei 60 fps ca. 0,25 s).
const TRAIL_POINTS: int = 15
var _zoom_current: float = 0.95
var _punch: float = 0.0
var _map_scale: float = 1.0
var _left_goal_x: float = -32.0
var _right_goal_x: float = 2592.0
var _field_center_y: float = 720.0

var _prev_ball_speed: float = 0.0
var _max_recent_speed: float = 0.0
var _last_kick: Dictionary = {}
var _last_scores: Vector2i = Vector2i.ZERO
var _last_saves_total: int = 0
var _finished_at_frame: int = -1

func _ready() -> void:
	if not MatchConfig.showcase:
		set_process(false)
		set_physics_process(false)
		return
	var a: Dictionary = MatchConfig.showcase_args
	fps = int(a.get("fps", "60"))
	duration = float(a.get("duration", "150"))
	events_path = str(a.get("events", "user://showcase_events.json"))
	base_zoom = float(a.get("zoom", "0.95"))
	_zoom_current = base_zoom
	# Showcase-Aufnahmen sollen nie an einem (nicht vorhandenen) Menschen haengen bleiben.
	process_mode = Node.PROCESS_MODE_ALWAYS
	call_deferred("_attach")

## Wartet, bis Main.tscn geladen ist und match_setup.gd seine (deferred) KIs gespawnt hat.
func _attach() -> void:
	while get_tree().current_scene == null or get_tree().current_scene.get_node_or_null("GameManager") == null:
		await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	_scene = get_tree().current_scene
	_gm = _scene.get_node("GameManager")
	_hud = _scene.get_node_or_null("HUD")
	_ball = get_tree().get_first_node_in_group("football") as Football

	_map_scale = MatchConfig.global_map_scale
	if MatchConfig.mode == "2v2":
		_map_scale *= MatchConfig.arena_scale_2v2
	elif MatchConfig.mode == "3v3":
		_map_scale *= MatchConfig.arena_scale_3v3
	_left_goal_x = _scene.get_node("LeftGoal").global_position.x
	_right_goal_x = _scene.get_node("RightGoal").global_position.x
	_field_center_y = 720.0 * _map_scale

	# Match-Laenge an die gewuenschte Clip-Laenge anpassen; die eingebaute Tor-Wiederholung
	# abschalten (das Schnitt-Skript macht seine eigene Zeitlupe - spart Renderzeit).
	_gm.match_duration = duration
	_gm.match_time_remaining = duration
	_gm.replay_recorder = null
	_gm.post_goal_pause = 1.8

	_setup_camera()
	if str(MatchConfig.showcase_args.get("trail", "1")) != "0":
		_setup_trail()
	_setup_hud()
	_active = true
	_log({"type": "start", "mode": MatchConfig.mode, "seed": MatchConfig.showcase_args.get("seed", "")})

func _setup_camera() -> void:
	_cam = Camera2D.new()
	_cam.name = "ShowcaseCamera"
	_cam.zoom = Vector2.ONE * base_zoom
	_cam.position_smoothing_enabled = true
	_cam.position_smoothing_speed = 3.5
	_cam.global_position = _ball.global_position if _ball else Vector2(1280, 720) * _map_scale
	_scene.add_child(_cam)
	_cam.make_current()

## Leuchtende Spur hinter dem Ball - auf dem Handy-Bildschirm ist der kleine graue Ball sonst
## kaum zu verfolgen. Nur im Showcase-Modus, im normalen Spiel gibt es sie nicht.
func _setup_trail() -> void:
	_trail = Line2D.new()
	_trail.name = "ShowcaseBallTrail"
	_trail.width = _ball.radius * 1.6 if _ball else 28.0
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 0.0))
	g.set_color(1, Color(1, 1, 1, 0.6))
	_trail.gradient = g
	var c := Curve.new()
	c.add_point(Vector2(0.0, 0.15))
	c.add_point(Vector2(1.0, 1.0))
	_trail.width_curve = c
	_trail.joint_mode = Line2D.LINE_JOINT_ROUND
	_trail.end_cap_mode = Line2D.LINE_CAP_ROUND
	_trail.antialiased = true
	_trail.z_index = -1
	_scene.add_child(_trail)

func _update_trail() -> void:
	if _trail == null or _ball == null:
		return
	if _ball.sim_frozen or not _ball.visible:
		_trail.clear_points()
		return
	var p: Vector2 = _ball.global_position
	# Nach einem Reset (Anstoss) springt der Ball - dann keine Linie quer uebers Feld ziehen.
	if _trail.get_point_count() > 0 and p.distance_to(_trail.get_point_position(_trail.get_point_count() - 1)) > 200.0:
		_trail.clear_points()
	_trail.add_point(p)
	while _trail.get_point_count() > TRAIL_POINTS:
		_trail.remove_point(0)

## HUD fuer 9:16 umbauen. Oben ca. 180 px und unten ca. 400 px verdeckt TikTok mit eigener UI -
## der Punktestand sitzt deshalb bewusst tiefer und groesser als im normalen Spiel.
func _setup_hud() -> void:
	if _hud == null:
		return
	var vw: Vector2 = get_viewport().get_visible_rect().size
	var ui_scale: float = clampf(vw.x / 640.0, 1.0, 2.0)
	for n in ["MenuButton", "DashIndicator", "ChargeBar", "ReplaySkipButton", "RecIndicator", "ReplayFrame"]:
		var node: CanvasItem = _hud.get_node_or_null(n)
		if node:
			node.visible = false
			node.process_mode = Node.PROCESS_MODE_DISABLED
	var scoreboard: Node2D = _hud.get_node_or_null("Scoreboard")
	if scoreboard:
		scoreboard.position = Vector2(vw.x / 2.0, 230.0)
		scoreboard.scale = Vector2.ONE * ui_scale
		scoreboard.left_label = str(MatchConfig.showcase_args.get("home", "HEIM"))
		scoreboard.right_label = str(MatchConfig.showcase_args.get("away", "GAST"))
		scoreboard.queue_redraw()
	var timer: Node2D = _hud.get_node_or_null("MatchTimer")
	if timer:
		timer.position = Vector2(vw.x / 2.0, 230.0 + 62.0 * ui_scale)
		timer.scale = Vector2.ONE * ui_scale
	for n in ["CountdownLabel", "MatchResultLabel"]:
		var label: Label = _hud.get_node_or_null(n)
		if label:
			label.offset_left = 0.0
			label.offset_right = vw.x
			label.offset_top = vw.y * 0.40
			label.offset_bottom = vw.y * 0.52
	var result_label: Label = _hud.get_node_or_null("MatchResultLabel")
	if result_label:
		result_label.add_theme_font_size_override("font_size", 72)

func _process(delta: float) -> void:
	if not _active:
		return
	# Absolute Frame-Nummer seit Spielstart = Frame-Nummer im aufgenommenen Video (Movie Maker
	# schreibt genau ein Bild pro Durchlauf), damit das Schnitt-Skript exakt schneiden kann.
	frame = Engine.get_process_frames()
	_update_camera(delta)
	_update_trail()
	_detect_events()
	_check_quit()

func _update_camera(delta: float) -> void:
	if _cam == null or _ball == null:
		return
	var vel: Vector2 = _ball.sim_velocity
	var look_ahead: Vector2 = (vel * 0.3).limit_length(320.0)
	var target: Vector2 = _ball.global_position + look_ahead
	# Hochformat zeigt die komplette Feldhoehe ohnehin fast ganz - vertikal nur halb mitgehen,
	# das wirkt ruhiger als ein starres Kleben am Ball.
	target.y = lerpf(_field_center_y, target.y, 0.55)
	_cam.global_position = target

	var dist_to_goal: float = minf(absf(_ball.global_position.x - _left_goal_x), absf(_ball.global_position.x - _right_goal_x))
	var attacking_fast: bool = dist_to_goal < 650.0 * _map_scale and vel.length() > 380.0
	var z: float = base_zoom * (1.15 if attacking_fast else 1.0)
	_punch = maxf(0.0, _punch - delta * 1.2)
	z *= 1.0 + 0.3 * _punch
	_zoom_current = lerpf(_zoom_current, z, 1.0 - exp(-3.0 * delta))
	_cam.zoom = Vector2.ONE * _zoom_current

func _detect_events() -> void:
	if _ball == null:
		return
	var speed: float = _ball.sim_velocity.length()
	if speed - _prev_ball_speed > KICK_SPEED_JUMP and not _ball.sim_frozen:
		var kicker: Node = _ball.last_toucher
		_last_kick = {
			"type": "kick",
			"frame": frame,
			"x": _ball.global_position.x,
			"y": _ball.global_position.y,
			"team": _team_of(kicker),
			"speed": speed,
		}
		_log(_last_kick)
		_max_recent_speed = speed
	_max_recent_speed = maxf(_max_recent_speed * 0.995, speed)
	_prev_ball_speed = speed

	var scores := Vector2i(_gm.score_player, _gm.score_ai)
	if scores != _last_scores:
		var scoring_team: String = "home" if scores.x > _last_scores.x else "away"
		var goal_x: float = _right_goal_x if scoring_team == "home" else _left_goal_x
		var shot_distance: float = -1.0
		if not _last_kick.is_empty():
			shot_distance = absf(goal_x - float(_last_kick["x"]))
		var scorer_team: String = _team_of(_ball.last_toucher)
		var own_goal: bool = scorer_team != "" and scorer_team != scoring_team
		var assist: bool = not own_goal and _ball.previous_toucher != null and _ball.previous_toucher != _ball.last_toucher \
			and _team_of(_ball.previous_toucher) == scoring_team
		var time_left: float = _gm.match_time_remaining
		_log({
			"type": "goal",
			"frame": frame,
			"team": scoring_team,
			"own_goal": own_goal,
			"shot_frame": _last_kick.get("frame", frame - fps * 2),
			"shot_distance": shot_distance,
			"ball_speed": _max_recent_speed,
			"assist": assist,
			"score_home": scores.x,
			"score_away": scores.y,
			"time_left": time_left,
			"overtime": _gm.match_phase == "overtime",
		})
		_last_scores = scores
		_punch = 1.0

	var saves_total: int = 0
	for u in get_tree().get_nodes_in_group("units"):
		saves_total += int(u.stat_saves)
	if saves_total > _last_saves_total:
		_log({"type": "save", "frame": frame, "team": _team_of(_ball.last_toucher), "ball_speed": _prev_ball_speed})
		_last_saves_total = saves_total

func _team_of(unit: Node) -> String:
	if unit == null or not ("own_goal_x" in unit):
		return ""
	return "home" if is_equal_approx(unit.own_goal_x, _left_goal_x) else "away"

func _check_quit() -> void:
	if _gm.match_phase == "finished" and _finished_at_frame < 0:
		_finished_at_frame = frame
		_log({"type": "match_end", "frame": frame, "score_home": _gm.score_player, "score_away": _gm.score_ai})
	var ended: bool = _finished_at_frame >= 0 and frame - _finished_at_frame > fps * 3
	var hard_cap: bool = frame > int((duration + 90.0) * fps)
	if ended or hard_cap:
		_active = false
		_write_events()
		get_tree().quit()

func _log(e: Dictionary) -> void:
	if not e.has("frame"):
		e["frame"] = frame
	events.append(e)

func _write_events() -> void:
	var f := FileAccess.open(events_path, FileAccess.WRITE)
	if f == null:
		push_error("Showcase: kann Events nicht schreiben nach " + events_path)
		return
	f.store_string(JSON.stringify({
		"fps": fps,
		"frames": frame,
		"mode": MatchConfig.mode,
		"seed": MatchConfig.showcase_args.get("seed", ""),
		"events": events,
	}, "  "))
	f.close()
