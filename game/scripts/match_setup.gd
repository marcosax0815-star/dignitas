extends Node

## Spawnt je nach MatchConfig.session_kind die passenden Einheiten.
##
## OFFLINE: unveraendertes Verhalten - der statische Player-Node in Main.tscn ist der lokale
## Mensch, drumherum werden 1, 3 oder 5 KI-Einheiten platziert (1v1/2v2/3v3).
##
## DEDICATED_SERVER / ONLINE_CLIENT: es gibt hier keinen "lokalen Menschen" im alten Sinn -
## der statische Player-Node wird deaktiviert (nicht geloescht, siehe _disable_static_player),
## und ALLE Slots (2 bei 1v1, 4 bei 2v2) werden gleichwertig als Player.tscn-Instanzen
## gespawnt. Server und Clients rechnen dieselbe deterministische Simulation; uebers Netz gehen
## nur Eingaben (siehe scripts/net/server_broadcast.gd). Nur die eigene Figur liest Tastatur/Maus.
const AI_SCENE: PackedScene = preload("res://scenes/AIOpponent.tscn")
const PLAYER_SCENE: PackedScene = preload("res://scenes/Player.tscn")
## Farbe fuer das "rechte" Team bei Online-Matches (kein Host/Mitspieler-Unterschied mehr -
## beide Team-Slots sind gleichwertige echte Spieler).
const AWAY_TEAM_COLOR: Color = Color(0, 0, 0, 1)
## Gegner (offline und online) sind weiss, man selbst schwarz.
const OPPONENT_COLOR: Color = Color(1, 1, 1, 1)
const OWN_COLOR: Color = Color(0, 0, 0, 1)

@export var left_goal_x: float = -32.0
@export var right_goal_x: float = 2592.0
@export var teammate_color: Color = Color(0.55, 0.75, 1.0)
@export var player_path: NodePath = ^"../Player"

## Alle gespawnten Einheiten in Reihenfolge (= Index in der Simulation).
var _spawned_units: Array = []

func _ready() -> void	:
	var s: float = MatchConfig.global_map_scale
	if MatchConfig.mode == "2v2":
		s *= MatchConfig.arena_scale_2v2
	elif MatchConfig.mode == "3v3":
		s *= MatchConfig.arena_scale_3v3
	left_goal_x *= s
	right_goal_x *= s

	match MatchConfig.session_kind:
		MatchConfig.SessionKind.OFFLINE:
			_setup_offline(s)
		_:
			_setup_online(s)

func _setup_offline(s: float) -> void:
	if MatchConfig.showcase:
		_setup_showcase(s)
		return
	var player := get_node(player_path)
	player.own_goal_x = left_goal_x
	player.target_goal_x = right_goal_x
	player.display_name = MatchConfig.player_name if not MatchConfig.player_name.is_empty() else "Player"
	_spawned_units.append(player)

	if MatchConfig.mode == "3v3":
		var teammate1 := _spawn_ai(Vector2(640, 260) * s, left_goal_x, right_goal_x)
		teammate1.color = teammate_color
		var teammate2 := _spawn_ai(Vector2(640, 1180) * s, left_goal_x, right_goal_x)
		teammate2.color = teammate_color
		# Nur die drei gegnerischen 3v3-KIs sind "elite" - die Mitspieler bleiben normal.
		_spawn_ai(Vector2(1920, 260) * s, right_goal_x, left_goal_x, true).color = OPPONENT_COLOR
		_spawn_ai(Vector2(1920, 720) * s, right_goal_x, left_goal_x, true).color = OPPONENT_COLOR
		_spawn_ai(Vector2(1920, 1180) * s, right_goal_x, left_goal_x, true).color = OPPONENT_COLOR
	elif MatchConfig.mode == "2v2":
		var teammate := _spawn_ai(Vector2(640, 300) * s, left_goal_x, right_goal_x)
		teammate.color = teammate_color
		# Nur die beiden gegnerischen 2v2-KIs sind "elite" - der Mitspieler bleibt normal.
		_spawn_ai(Vector2(1920, 500) * s, right_goal_x, left_goal_x, true).color = OPPONENT_COLOR
		_spawn_ai(Vector2(1920, 940) * s, right_goal_x, left_goal_x, true).color = OPPONENT_COLOR
	else:
		# Gleich stark wie die gegnerischen 2v2-KIs.
		_spawn_ai(Vector2(1920, 720) * s, right_goal_x, left_goal_x, true).color = OPPONENT_COLOR
	_start_sim.call_deferred(s)

## Nach dem (verzoegerten) Einfuegen aller Einheiten: Simulation starten. Reihenfolge = Sim-
## Index: zuerst der Mensch (falls vorhanden), dann die KIs in Spawn-Reihenfolge.
func _start_sim(s: float) -> void:
	var runner: Node = get_node("../SimRunner")
	runner.start_offline(_spawned_units.duplicate(), s)

## Showcase-Modus (Aufnahmen fuer Social Media): KI gegen KI, kein Mensch. Der statische
## Player wird wie bei Online-Matches inert gemacht, beide Teams bestehen komplett aus KIs.
## Linkes Team weiss (wie sonst der Spieler) + hellblaue Mitspieler, rechtes Team schwarz.
func _setup_showcase(s: float) -> void:
	_disable_static_player()
	var left_positions: Array
	var right_positions: Array
	match MatchConfig.mode:
		"3v3":
			left_positions = [Vector2(640, 720), Vector2(640, 260), Vector2(640, 1180)]
			right_positions = [Vector2(1920, 260), Vector2(1920, 720), Vector2(1920, 1180)]
		"2v2":
			left_positions = [Vector2(640, 720), Vector2(640, 300)]
			right_positions = [Vector2(1920, 500), Vector2(1920, 940)]
		_:
			left_positions = [Vector2(640, 720)]
			right_positions = [Vector2(1920, 720)]
	var elite_left: bool = str(MatchConfig.showcase_args.get("elite", "")).contains("left")
	var elite_right: bool = str(MatchConfig.showcase_args.get("elite", "")).contains("right")
	for i in range(left_positions.size()):
		var ai := _spawn_ai(left_positions[i] * s, left_goal_x, right_goal_x, elite_left)
		ai.color = Color(1, 1, 1, 1) if i == 0 else teammate_color
	for i in range(right_positions.size()):
		_spawn_ai(right_positions[i] * s, right_goal_x, left_goal_x, elite_right)
	_start_sim.call_deferred(s)

func _spawn_ai(pos: Vector2, own_goal_x: float, target_goal_x: float, elite: bool = false) -> Node:
	var ai := AI_SCENE.instantiate()
	ai.position = pos
	ai.own_goal_x = own_goal_x
	ai.target_goal_x = target_goal_x
	if elite:
		ai.aim_error = 0.0
	if not MatchConfig.showcase:
		ai.display_name = "AI"
	_spawned_units.append(ai)
	# Main baut beim Szenenstart noch seine eigenen Kinder auf - add_child muss
	# deshalb verzoegert werden, sonst lehnt Godot es mit einem Fehler ab.
	get_parent().call_deferred("add_child", ai)
	return ai

## Nur fuer den 1v1-Gegner: deutlich langsamere/unregelmaessigere Reaktion (faellt auf
## Finten/Richtungswechsel rein, statt sie sofort zu kontern) und mehr Abstand beim Anlaufen
## (drängt den Ball nicht sofort ab, sondern laesst dem Spieler Raum zum Austricksen).
func _make_easy(ai: Node) -> void:
	ai.reaction_time = 0.5
	ai.reaction_time_jitter = 0.35
	ai.approach_offset = 140.0
	ai.aim_error = 55.0

func _setup_online(s: float) -> void:
	_disable_static_player()

	var slot_count: int = 4 if MatchConfig.mode == "2v2" else 2
	var is_server: bool = MatchConfig.session_kind == MatchConfig.SessionKind.DEDICATED_SERVER
	var local_slot: int = MatchConfig.online_slot if not is_server else -1

	var my_team: String = _team_for_slot(local_slot) if local_slot >= 0 else "left"
	for slot in range(slot_count):
		var pos: Vector2 = _slot_position(slot) * s
		var team: String = _team_for_slot(slot)
		var own_x: float = left_goal_x if team == "left" else right_goal_x
		var target_x: float = right_goal_x if team == "left" else left_goal_x
		# Aus Sicht dieses Rechners: man selbst ist immer schwarz, ein Mitspieler hellblau (wie
		# offline die KI-Mitspieler), die Gegner weiss.
		var tint: Color = OPPONENT_COLOR
		if slot == local_slot:
			tint = OWN_COLOR
		elif team == my_team:
			tint = teammate_color
		var is_local: bool = not is_server and slot == local_slot
		if slot in MatchConfig.online_ai_slots:
			# Diesen Platz spielt die KI (Entscheidungen nur auf dem Server, die Clients bekommen
			# ihre Eingaben wie die jedes anderen Spielers).
			# Gegner-KI so stark wie offline; KI als Mitspieler eines Menschen normal.
			var human_in_team: bool = false
			for other in range(slot_count):
				if other != slot and not (other in MatchConfig.online_ai_slots) and _team_for_slot(other) == team:
					human_in_team = true
			var ai: Node = _spawn_ai(pos, own_x, target_x, not human_in_team)
			ai.name = "AI_%d" % slot
			ai.unit_id = slot
			ai.color = tint
			continue
		_spawn_online_player(pos, own_x, target_x, slot, tint, is_server, is_local)
	_start_online_sim.call_deferred(s, slot_count, local_slot)

## Nach dem (deferred) Einfuegen der Spieler: gleiche Simulation auf Server und Clients aufbauen.
func _start_online_sim(s: float, slot_count: int, local_slot: int) -> void:
	var runner: Node = get_node("../SimRunner")
	runner.build(_spawned_units.duplicate(), s)
	var net: Node = get_node("../ServerBroadcast")
	net.on_sim_ready(slot_count, local_slot)

func _team_for_slot(slot: int) -> String:
	if MatchConfig.mode == "2v2":
		return "left" if slot < 2 else "right"
	return "left" if slot == 0 else "right"

func _slot_position(slot: int) -> Vector2:
	if MatchConfig.mode == "2v2":
		return [Vector2(640, 720), Vector2(640, 300), Vector2(1920, 500), Vector2(1920, 940)][slot]
	return [Vector2(640, 720), Vector2(1920, 720)][slot]

## Der statische Player-Node bleibt Teil der Szene (einfacher als ihn zur Laufzeit zu
## entfernen), wird aber komplett inert gemacht: unsichtbar, eingefroren, aus der
## "units"-Gruppe entfernt (sonst wuerde er als fuenfte/dritte Phantom-Einheit mitzaehlen).
## Seine Kamera ist per .tscn current=true vorbelegt, wird aber nicht explizit deaktiviert -
## das ist auch gar nicht noetig (und diese Camera2D-Version hat ohnehin kein clear_current()):
## sobald der lokale Spieler online seine eigene Kamera per make_current() aktiviert, verdraengt
## das automatisch jede andere.
func _disable_static_player() -> void:
	var static_player := get_node(player_path)
	static_player.visible = false
	static_player.freeze = true
	static_player.remove_from_group("units")
	# Ohne das bliebe er als unsichtbares Hindernis auf dem Feld stehen (Online + Showcase).
	static_player.collision_layer = 0
	static_player.collision_mask = 0
	static_player.global_position = Vector2(-100000, -100000)

func _spawn_online_player(pos: Vector2, own_goal_x: float, target_goal_x: float, slot: int, tint: Color, is_server: bool, is_local: bool) -> void:
	var instance := PLAYER_SCENE.instantiate()
	# Fester, deterministischer Name statt Godots Auto-Nummerierung ("Player", "Player2", ...):
	# der Client haengt sich per rpc_id() an genau diesen Pfad - er MUSS auf beiden Seiten
	# identisch sein, egal in welcher Reihenfolge/mit welchen anderen Nodes das passiert.
	instance.name = "Player_%d" % slot
	instance.position = pos
	instance.own_goal_x = own_goal_x
	instance.target_goal_x = target_goal_x
	instance.unit_id = slot
	instance.color = tint
	instance.display_name = MatchConfig.online_name(slot)
	# Nur die eigene Figur liest Tastatur/Maus; alle anderen bekommen ihre Eingaben uebers Netz.
	instance.is_local_human = is_local
	_spawned_units.append(instance)

	var camera: Camera2D = instance.get_node("Camera2D")
	if is_local:
		var scale_factor: float = MatchConfig.global_map_scale
		if MatchConfig.mode == "2v2":
			scale_factor *= MatchConfig.arena_scale_2v2
		camera.limit_left = int(camera.limit_left * scale_factor)
		camera.limit_top = int(camera.limit_top * scale_factor)
		camera.limit_right = int(camera.limit_right * scale_factor)
		camera.limit_bottom = int(camera.limit_bottom * scale_factor)

	get_parent().call_deferred("add_child", instance)
	if is_local:
		_activate_camera(camera)

## In dieser Godot-Installation ist der Property-Zugriff "camera.current = x" (lesend wie
## schreibend) nachweislich defekt (wirft "Invalid assignment/access of property or key
## 'current'..." - reproduziert sogar in einer isolierten Minimal-Szene ganz ohne unseren
## restlichen Code); "clear_current()" existiert in dieser Version zudem gar nicht erst.
## make_current() ist der zuverlaessige Ersatz - deaktiviert dabei automatisch jede andere
## gerade aktive Camera2D im selben Viewport, ein separates "deaktivieren" ist nie noetig.
## Erfordert is_inside_tree(), muss also NACH dem (ebenfalls deferred) add_child in dieselbe
## Deferred-Queue - deshalb hier selbst deferred, aufgerufen erst nachdem add_child() schon
## in der Warteschlange steht.
func _activate_camera(camera: Camera2D) -> void:
	camera.call_deferred("make_current")
