extends Control

## Alle Menue-Elemente sind fuer 1600x900 positioniert. In breiteren/hoeheren Fenstern
## (Browser!) wird dieser Bereich mittig gesetzt und der Sternenhimmel fuellt das ganze Fenster.
const DESIGN_SIZE := Vector2(1600, 900)
var _layout_offset := Vector2.ZERO

@onready var background: ColorRect = $BackgroundEffect
@onready var title_label: Label = $TitleLabel
@onready var play_offline_button: Button = $PlayOfflineButton
@onready var multiplayer_button: Button = $MultiplayerButton
@onready var options_button: Button = $OptionsButton
@onready var friends_button: Button = $FriendsButton
## Namens-Leiste oben rechts (in _create_name_bar gebaut).
var _name_bar: Control = null
var name_edit: LineEdit = null
var _name_edit_hint: Label = null
@onready var friends_panel: Control = $FriendsPanel
@onready var friends_back_button: Button = $FriendsPanel/FriendsBackButton
@onready var mode_panel: Control = $ModePanel
@onready var mode_1v1_button: Button = $ModePanel/Mode1v1Button
@onready var mode_2v2_button: Button = $ModePanel/Mode2v2Button
@onready var mode_3v3_button: Button = $ModePanel/Mode3v3Button
@onready var back_button: Button = $ModePanel/BackButton
@onready var options_panel: Panel = $OptionsPanel
@onready var controls_button: Button = $OptionsPanel/ControlsButton
@onready var options_back_button: Button = $OptionsPanel/OptionsBackButton
@onready var controls_panel: Panel = $ControlsPanel
@onready var controls_back_button: Button = $ControlsPanel/ControlsBackButton

@onready var mp_mode_panel: Control = $MultiplayerModePanel
@onready var mp_1v1_button: Button = $MultiplayerModePanel/Mp1v1Button
@onready var mp_2v2_button: Button = $MultiplayerModePanel/Mp2v2Button
@onready var mp_back_button: Button = $MultiplayerModePanel/MpBackButton
@onready var room_1v1_button: Button = $FriendsPanel/Room1v1Button
@onready var room_2v2_button: Button = $FriendsPanel/Room2v2Button

@onready var searching_panel: Panel = $SearchingPanel
@onready var searching_label: Label = $SearchingPanel/SearchingLabel
@onready var search_cancel_button: Button = $SearchingPanel/SearchCancelButton
@onready var ai_fallback_label: Label = $SearchingPanel/AiFallbackLabel
@onready var room_code_label: Label = $SearchingPanel/RoomCodeLabel
@onready var room_link_edit: LineEdit = $SearchingPanel/RoomLinkEdit
@onready var copy_link_button: Button = $SearchingPanel/CopyLinkButton
@onready var start_room_button: Button = $SearchingPanel/StartRoomButton

## Privater Raum: Code (leer = kein Raum) und Einladungslink.
var _room_code: String = ""
var _room_link: String = ""
## Abbrechen-Button: normale Position (Suche) und weiter unten (Raum, unter Link/Buttons).
const CANCEL_POS_SEARCH := Vector2(650, 500)
const CANCEL_POS_ROOM := Vector2(650, 720)

## Link zum Dignitas-Discord (Button unten rechts auf der Startseite).
const DISCORD_URL: String = "https://discord.gg/dmxEjAyRwW"
var _discord_button: TextureButton = null

## Wird so lange kein Gegner gefunden, geht es automatisch gegen die KI los (gleicher Modus).
const AI_FALLBACK_SECONDS: float = 10.0
## Restzeit bis zum KI-Match (Anzeige) und ob gerade gesucht wird.
var _ai_fallback_left: float = -1.0
var _search_active: bool = false
@onready var matchmaking_client: Node = $MatchmakingClient

## Verhindert, dass ein spaeter noch feuernder Verbindungs-Timeout nach einer bereits
## erfolgreichen Verbindung faelschlich einen Fehler anzeigt.
var _connect_resolved: bool = false

func _ready() -> void:
	_create_discord_button()
	_create_name_bar()
	_create_leaderboard()
	mode_panel.visible = false
	options_panel.visible = false
	controls_panel.visible = false
	mp_mode_panel.visible = false
	friends_panel.visible = false
	searching_panel.visible = false

	play_offline_button.pressed.connect(_on_play_offline_pressed)
	mode_1v1_button.pressed.connect(_on_mode_selected.bind("1v1"))
	mode_2v2_button.pressed.connect(_on_mode_selected.bind("2v2"))
	mode_3v3_button.pressed.connect(_on_mode_selected.bind("3v3"))
	back_button.pressed.connect(_on_back_pressed)
	options_button.pressed.connect(_on_options_pressed)
	controls_button.pressed.connect(_on_controls_pressed)
	options_back_button.pressed.connect(_on_options_back_pressed)
	controls_back_button.pressed.connect(_on_controls_back_pressed)

	multiplayer_button.pressed.connect(_on_multiplayer_pressed)
	mp_1v1_button.pressed.connect(_on_mp_mode_selected.bind("1v1"))
	mp_2v2_button.pressed.connect(_on_mp_mode_selected.bind("2v2"))
	mp_back_button.pressed.connect(_on_mp_back_pressed)
	friends_button.pressed.connect(_on_friends_pressed)
	friends_back_button.pressed.connect(_on_friends_back_pressed)
	room_1v1_button.pressed.connect(_on_create_room_pressed.bind("1v1"))
	room_2v2_button.pressed.connect(_on_create_room_pressed.bind("2v2"))
	copy_link_button.pressed.connect(_on_copy_link_pressed)
	start_room_button.pressed.connect(func() -> void: matchmaking_client.start_room())
	search_cancel_button.pressed.connect(_on_search_cancel_pressed)
	_style_link_box()

	matchmaking_client.search_status.connect(_on_search_status)
	matchmaking_client.match_found.connect(_on_match_found)
	matchmaking_client.search_failed.connect(_on_search_failed)
	matchmaking_client.no_match.connect(_start_ai_fallback)
	matchmaking_client.room_update.connect(_on_room_update)
	matchmaking_client.room_starting.connect(_on_room_starting)

	_set_scale_pivots()
	_relayout()
	get_viewport().size_changed.connect(_relayout)

	# Ohne laufenden Online-Server wuerde der Multiplayer-Button nur ins Leere verbinden -
	# deshalb gesperrt, bis NetConfig.ONLINE_ENABLED gesetzt ist.
	if not NetConfig.ONLINE_ENABLED:
		multiplayer_button.disabled = true
		multiplayer_button.text = "Multiplayer (bald)"
		friends_button.disabled = true
		return

	# Ueber einen Einladungslink geoeffnet (?room=CODE) -> direkt dem Raum beitreten
	# (nur einmal pro Seitenaufruf, nicht nochmal nach dem Match).
	var code: String = _room_code_from_url()
	if not code.is_empty() and not MatchConfig.room_link_used:
		MatchConfig.room_link_used = true
		MatchConfig.menu_action = ""
		_join_room(code)

	# Vom Siegerbildschirm ("PLAY AGAIN"): direkt neu suchen bzw. Revanche-Raum betreten.
	var action: String = MatchConfig.menu_action
	MatchConfig.menu_action = ""
	if action == "search":
		_hide_front_buttons()
		_on_mp_mode_selected(MatchConfig.mode)
	elif action == "rematch" and not MatchConfig.last_room_code.is_empty():
		_rematch_room()

var _menu_scale: float = 1.0
var _scaled_controls: Array = []

## Drehpunkt jedes Menue-Elements auf die Bildschirmmitte legen - dann waechst beim Vergroessern
## (Handy) alles gleichmaessig von der Mitte weg und die Abstaende bleiben stimmig.
func _set_scale_pivots() -> void:
	var center: Vector2 = DESIGN_SIZE / 2.0
	for child in get_children():
		if child == background or child == _discord_button or child == _name_bar or child == _board or child == _board_button or not (child is Control):
			continue
		if child is Panel:
			for inner in child.get_children():
				if inner is Control:
					inner.pivot_offset = center - inner.position
					_scaled_controls.append(inner)
		else:
			child.pivot_offset = center - child.position
			_scaled_controls.append(child)

func _relayout() -> void:
	var visible_size: Vector2 = get_viewport_rect().size
	var new_offset: Vector2 = ((visible_size - DESIGN_SIZE) / 2.0).max(Vector2.ZERO).round()
	var delta: Vector2 = new_offset - _layout_offset
	for child in get_children():
		if child is Panel:
			# Vollbild-Ebenen (Suche, Optionen, Steuerung) mit grauem Hintergrund: Flaeche
			# deckt das ganze Fenster ab, nur der Inhalt wird mittig gesetzt.
			child.position = Vector2.ZERO
			child.size = visible_size
			for inner in child.get_children():
				if inner is Control:
					inner.position += delta
		elif child is Control and child != background and child != _discord_button and child != _name_bar and child != _board and child != _board_button:
			child.position += delta
	_layout_offset = new_offset
	# Handy: Menue etwas groesser (um die Bildschirmmitte, damit es nicht ueber den Rand waechst).
	_menu_scale = UiScale.menu(get_viewport())
	for c in _scaled_controls:
		if is_instance_valid(c):
			c.scale = Vector2(_menu_scale, _menu_scale)
	if _discord_button:
		_discord_button.scale = Vector2(_menu_scale, _menu_scale)
		# Sichtbare Groesse waechst um die Mitte (pivot) - rechte untere Ecke bleibt am Rand.
		var grow: Vector2 = _discord_button.size * (_menu_scale - 1.0) / 2.0
		_discord_button.position = visible_size - _discord_button.size - Vector2(36, 32) * _menu_scale - grow
	if _board:
		# Senkrechter Button am linken Rand (um -90 Grad gedreht: er waechst von seiner Position
		# aus nach oben), die Liste rechts daneben - beides senkrecht mittig.
		var m: float = _menu_scale
		var tab_len: float = BOARD_BUTTON_SIZE.x * m
		var tab_top: float = round((visible_size.y - tab_len) / 2.0)
		_board_button.scale = Vector2(m, m)
		_board_button.position = Vector2(BOARD_EDGE * m, tab_top + tab_len)
		_board.scale = Vector2(m, m)
		_board.position = Vector2((BOARD_EDGE + BOARD_BUTTON_SIZE.y + BOARD_GAP) * m,
			round((visible_size.y - _board.size.y * m) / 2.0))
	if _name_bar:
		# Oben rechts in der Ecke; waechst auf dem Handy von dieser Ecke aus nach links/unten.
		_name_bar.scale = Vector2(_menu_scale, _menu_scale)
		_name_bar.position = Vector2(visible_size.x - 32.0 * _menu_scale - _name_bar.size.x, 26.0 * _menu_scale)
	background.position = Vector2.ZERO
	background.size = visible_size
	if background.material is ShaderMaterial:
		(background.material as ShaderMaterial).set_shader_parameter("resolution", visible_size)

## Nur das Discord-Logo unten rechts (ohne Rahmen/Text): oeffnet den Discord-Server in einem
## neuen Tab. Beim Darueberfahren leicht heller und groesser.
func _create_discord_button() -> void:
	var b := TextureButton.new()
	b.name = "DiscordButton"
	b.texture_normal = preload("res://theme/discord_logo.png")
	b.ignore_texture_size = true
	b.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
	b.size = Vector2(72, 52)
	b.pivot_offset = b.size / 2.0
	b.tooltip_text = "Join our Discord"
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.pressed.connect(func() -> void: OS.shell_open(DISCORD_URL))
	b.mouse_entered.connect(func() -> void:
		b.modulate = Color(1.15, 1.15, 1.15)
		b.scale = Vector2(1.08, 1.08) * _menu_scale)
	b.mouse_exited.connect(func() -> void:
		b.modulate = Color(1, 1, 1)
		b.scale = Vector2.ONE * _menu_scale)
	add_child(b)
	_discord_button = b

func _hide_front_buttons() -> void:
	if _name_bar:
		_name_bar.visible = false
	if _board:
		_board.visible = false
		_board_button.visible = false
	title_label.visible = false
	play_offline_button.visible = false
	multiplayer_button.visible = false
	friends_button.visible = false
	options_button.visible = false

func _show_front_buttons() -> void:
	if _name_bar:
		_name_bar.visible = true
	if _board:
		_board.visible = _board_open
		_board_button.visible = true
	title_label.visible = true
	play_offline_button.visible = true
	multiplayer_button.visible = true
	friends_button.visible = true
	options_button.visible = true

func _on_play_offline_pressed() -> void:
	_hide_front_buttons()
	mode_panel.visible = true

func _on_back_pressed() -> void:
	mode_panel.visible = false
	_show_front_buttons()

func _on_mode_selected(mode: String) -> void:
	Analytics.event("Spiel gegen KI", {"modus": mode})
	MatchConfig.mode = mode
	# Verhindert, dass ein Online-State von einer frueheren Session (Prozess laeuft ueber
	# Szenenwechsel hinweg weiter) in ein neues Offline-Match durchsickert.
	MatchConfig.session_kind = MatchConfig.SessionKind.OFFLINE
	MatchConfig.last_entry = "offline"
	get_tree().change_scene_to_file("res://scenes/Main.tscn")

func _on_options_pressed() -> void:
	_hide_front_buttons()
	options_panel.visible = true

func _on_options_back_pressed() -> void:
	options_panel.visible = false
	_show_front_buttons()

func _on_controls_pressed() -> void:
	if controls_panel.has_method("refresh"):
		controls_panel.refresh()
	options_panel.visible = false
	controls_panel.visible = true

func _on_controls_back_pressed() -> void:
	controls_panel.visible = false
	options_panel.visible = true

func _on_multiplayer_pressed() -> void:
	_hide_front_buttons()
	mp_mode_panel.visible = true

func _on_mp_back_pressed() -> void:
	mp_mode_panel.visible = false
	_show_front_buttons()

func _on_mp_mode_selected(mode: String) -> void:
	Analytics.event("Multiplayer-Suche", {"modus": mode})
	MatchConfig.mode = mode
	MatchConfig.last_entry = "search"
	mp_mode_panel.visible = false
	_set_room_ui(false)
	searching_label.text = "Connecting..."
	searching_panel.visible = true
	_ai_fallback_left = AI_FALLBACK_SECONDS
	_search_active = true
	_update_ai_fallback_label()
	matchmaking_client.start_search(mode)

func _process(delta: float) -> void:
	_poll_board(delta)
	if not _search_active or not searching_panel.visible:
		return
	_ai_fallback_left -= delta
	# Der Server entscheidet nach 10 s (2v2: wer sonst noch sucht, spielt mit; sonst KI).
	# Nur falls er nicht antwortet, geht es nach 5 s Extra-Wartezeit selbst offline los.
	if _ai_fallback_left <= -5.0:
		_start_ai_fallback()
	else:
		_update_ai_fallback_label()

func _update_ai_fallback_label() -> void:
	if not _search_active:
		ai_fallback_label.text = ""
		return
	var secs: int = maxi(0, ceili(_ai_fallback_left))
	if MatchConfig.mode == "2v2":
		ai_fallback_label.text = "In %d seconds everyone who is searching plays together vs AI" % secs
	else:
		ai_fallback_label.text = "No opponent? In %d seconds you'll play vs AI" % secs

## Kein Gegner (Server meldet "no_match", oder er antwortet nicht): Suche beenden und ein normales
## Offline-Match gegen die KI starten.
func _start_ai_fallback() -> void:
	if not _search_active or not searching_panel.visible:
		return
	_search_active = false
	matchmaking_client.cancel_search()
	searching_label.text = "No opponent found - playing vs AI"
	ai_fallback_label.text = ""
	await get_tree().create_timer(1.0).timeout
	if not is_inside_tree():
		return
	_on_mode_selected(MatchConfig.mode)
	# "PLAY AGAIN" soll danach wieder online suchen (nicht nur nochmal gegen die KI).
	MatchConfig.last_entry = "search"

func _on_search_status(text: String) -> void:
	searching_label.text = text

func _on_search_cancel_pressed() -> void:
	_search_active = false
	_update_ai_fallback_label()
	matchmaking_client.cancel_search()
	searching_panel.visible = false
	_set_room_ui(false)
	_show_front_buttons()

# --- Private Raeume (Einladungslink) ---------------------------------------------------------

func _on_friends_pressed() -> void:
	_hide_front_buttons()
	friends_panel.visible = true

func _on_friends_back_pressed() -> void:
	friends_panel.visible = false
	_show_front_buttons()

func _on_create_room_pressed(mode: String) -> void:
	Analytics.event("Raum erstellt", {"modus": mode})
	MatchConfig.mode = mode
	MatchConfig.last_entry = "room"
	friends_panel.visible = false
	_hide_front_buttons()
	_set_room_ui(true)
	room_code_label.text = "ROOM"
	searching_label.text = "Creating room..."
	searching_panel.visible = true
	matchmaking_client.create_room(mode)

func _join_room(code: String) -> void:
	Analytics.event("Raum beigetreten", {})
	MatchConfig.last_entry = "room"
	MatchConfig.last_room_code = code.strip_edges().to_upper()
	_hide_front_buttons()
	mp_mode_panel.visible = false
	friends_panel.visible = false
	_set_room_ui(true)
	room_code_label.text = "ROOM  " + code
	searching_label.text = "Joining room..."
	copy_link_button.visible = false
	room_link_edit.visible = false
	searching_panel.visible = true
	matchmaking_client.join_room(code)

## Revanche nach einem Raum-Match: beide Spieler landen im selben neuen Raum (Code + "-2" ...),
## wer zuerst kommt, erstellt ihn - sind alle da, startet das Match automatisch.
func _rematch_room() -> void:
	var code: String = MatchConfig.rematch_code(MatchConfig.last_room_code)
	MatchConfig.last_entry = "room"
	MatchConfig.last_room_code = code
	_hide_front_buttons()
	mp_mode_panel.visible = false
	friends_panel.visible = false
	_set_room_ui(true)
	room_code_label.text = "ROOM  " + code
	searching_label.text = "Waiting for the others..."
	copy_link_button.visible = false
	room_link_edit.visible = false
	searching_panel.visible = true
	matchmaking_client.rematch_room(code, MatchConfig.mode)

func _on_room_update(code: String, mode: String, players: int, needed: int, is_host: bool) -> void:
	if not searching_panel.visible:
		return
	MatchConfig.mode = mode
	MatchConfig.last_room_code = code
	_room_code = code
	_room_link = _make_room_link(code)
	_set_room_ui(true)
	room_code_label.text = "ROOM  " + code
	ai_fallback_label.text = ("1 vs 1" if mode == "1v1" else "2 vs 2") + "   |   %d / %d players" % [players, needed]
	room_link_edit.text = _room_link
	room_link_edit.visible = true
	copy_link_button.visible = true
	if players < 2:
		# Revanche-Raum: der Freund kommt ueber seinen "PLAY AGAIN"-Button von selbst nach.
		searching_label.text = "Waiting for your friend..." if code.contains("-") else "Send the link to a friend"
	elif is_host:
		searching_label.text = "Waiting for more players..."
	else:
		searching_label.text = "Waiting for the host to start..."
	# 2v2: der Host kann ab 2 Spielern starten, freie Plaetze spielt die KI.
	start_room_button.visible = is_host and mode == "2v2" and players >= 2 and players < needed
	if start_room_button.visible:
		start_room_button.text = "Start now (%d AI)" % (needed - players)

func _on_room_starting() -> void:
	start_room_button.visible = false
	copy_link_button.visible = false
	room_link_edit.visible = false
	ai_fallback_label.text = "1 vs 1" if MatchConfig.mode == "1v1" else "2 vs 2"
	searching_label.text = "Starting match..."

## Schaltet zwischen Such- und Raum-Ansicht im selben Panel um.
func _set_room_ui(on: bool) -> void:
	if not on:
		_room_code = ""
		_room_link = ""
	room_code_label.visible = on
	room_link_edit.visible = on and not _room_link.is_empty()
	copy_link_button.visible = on and not _room_link.is_empty()
	copy_link_button.text = "Copy Link"
	start_room_button.visible = false
	ai_fallback_label.text = ""
	search_cancel_button.text = "Leave Room" if on else "Cancel"
	var cancel_pos: Vector2 = CANCEL_POS_ROOM if on else CANCEL_POS_SEARCH
	search_cancel_button.position = cancel_pos + _layout_offset
	search_cancel_button.pivot_offset = DESIGN_SIZE / 2.0 - cancel_pos

func _make_room_link(code: String) -> String:
	if OS.has_feature("web"):
		var base: Variant = JavaScriptBridge.eval("location.origin + location.pathname", true)
		if base is String and not (base as String).is_empty():
			return "%s?room=%s" % [base, code]
	return "https://%s/?room=%s" % [NetConfig.PUBLIC_HOST, code]

func _room_code_from_url() -> String:
	if not OS.has_feature("web"):
		return ""
	var code: Variant = JavaScriptBridge.eval("(new URLSearchParams(location.search).get('room') || '')", true)
	if code is String:
		return (code as String).strip_edges().to_upper().left(8)
	return ""

## Link in die Zwischenablage. Im Browser ueber navigator.clipboard (mit Fallbacks); klappt
## gar nichts, erscheint ein Fenster, aus dem man den Link selbst kopieren kann.
func _on_copy_link_pressed() -> void:
	if _room_link.is_empty():
		return
	if not OS.has_feature("web"):
		DisplayServer.clipboard_set(_room_link)
		_show_copied()
		return
	JavaScriptBridge.eval("""
		(function(text) {
			window.dgCopyResult = 0;
			var done = function(r) { window.dgCopyResult = r; };
			var legacy = function() {
				try {
					var ta = document.createElement('textarea');
					ta.value = text; ta.setAttribute('readonly', '');
					ta.style.position = 'fixed'; ta.style.top = '0'; ta.style.opacity = '0';
					document.body.appendChild(ta); ta.select();
					var ok = document.execCommand('copy');
					document.body.removeChild(ta);
					var c = document.querySelector('canvas'); if (c) c.focus();
					done(ok ? 1 : -1);
				} catch (e) { done(-1); }
			};
			if (navigator.clipboard && window.isSecureContext) {
				navigator.clipboard.writeText(text).then(function() { done(1); }, legacy);
			} else { legacy(); }
		})(%s);
	""" % JSON.stringify(_room_link), true)
	for i in range(30):
		await get_tree().create_timer(0.05).timeout
		var r: Variant = JavaScriptBridge.eval("window.dgCopyResult", true)
		if r != null and int(r) != 0:
			if int(r) == 1:
				_show_copied()
			else:
				JavaScriptBridge.eval("window.prompt('Copy this link and send it to your friend:', %s)" % JSON.stringify(_room_link), true)
			return

func _show_copied() -> void:
	copy_link_button.text = "Copied!"
	await get_tree().create_timer(1.6).timeout
	if is_inside_tree() and copy_link_button.text == "Copied!":
		copy_link_button.text = "Copy Link"

# --- Spielername ----------------------------------------------------------------------------

# --- Rangliste (Siegesserien) -----------------------------------------------------------------

var _board: Control = null
## Senkrechter Button am linken Rand (Schrift von unten nach oben) - klappt die Rangliste
## rechts daneben auf/zu. Groesse ungedreht (Laenge x Dicke).
var _board_button: Button = null
var _board_open: bool = false
const BOARD_BUTTON_SIZE := Vector2(420, 60)
const BOARD_GAP: float = 14.0
const BOARD_EDGE: float = 12.0
var _board_wait: bool = false
var _board_timer: float = 0.0
const BOARD_REFRESH_SECONDS: float = 30.0

func _create_leaderboard() -> void:
	_board_button = Button.new()
	_board_button.name = "LeaderboardButton"
	_board_button.focus_mode = Control.FOCUS_NONE
	_board_button.add_theme_font_size_override("font_size", 22)
	_board_button.size = BOARD_BUTTON_SIZE
	_board_button.rotation = -PI / 2.0
	_board_button.pressed.connect(_toggle_board)
	add_child(_board_button)
	_board = Control.new()
	_board.name = "Leaderboard"
	_board.set_script(preload("res://scripts/leaderboard_panel.gd"))
	add_child(_board)
	_board.visible = false
	_update_board_button()

func _toggle_board() -> void:
	_board_open = not _board_open
	_board.visible = _board_open
	_update_board_button()
	if _board_open:
		_board_timer = 0.0
		_fetch_board()

func _update_board_button() -> void:
	_board_button.text = "WIN STREAKS   " + ("-" if _board_open else "+")

## leaderboard.json liegt neben dem Spiel auf dem Server (schreibt der Matchmaking-Server).
func _fetch_board() -> void:
	if not OS.has_feature("web"):
		_board.set_failed()
		return
	_board_wait = true
	JavaScriptBridge.eval("""
		window.dgBoard = undefined;
		fetch('leaderboard.json?t=' + Date.now(), {cache: 'no-store'})
			.then(function(r) { return r.ok ? r.text() : 'ERR'; })
			.then(function(t) { window.dgBoard = t; })
			.catch(function() { window.dgBoard = 'ERR'; });
	""", true)

func _poll_board(delta: float) -> void:
	if _board == null:
		return
	_board_timer += delta
	if _board_wait:
		var r: Variant = JavaScriptBridge.eval("window.dgBoard === undefined ? null : window.dgBoard", true)
		if r is String:
			_board_wait = false
			var parsed: Variant = JSON.parse_string(r)
			if parsed is Dictionary:
				_board.set_data(parsed)
			else:
				_board.set_failed()
	elif _board_timer >= BOARD_REFRESH_SECONDS and _board.visible and _board_open:
		_board_timer = 0.0
		_fetch_board()

## Leiste oben rechts: "NAME" + Eingabefeld. Am PC direkt reinklicken und tippen (Enter oder
## wegklicken speichert), am Handy oeffnet Antippen ein Eingabefenster des Browsers.
func _create_name_bar() -> void:
	var bar := PanelContainer.new()
	bar.name = "NameBar"
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.05, 0.08, 0.85)
	sb.border_color = Color(1, 1, 1, 0.55)
	sb.set_border_width_all(2)
	sb.skew = Vector2(0.3, 0)
	sb.content_margin_left = 26
	sb.content_margin_right = 26
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	bar.add_theme_stylebox_override("panel", sb)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	bar.add_child(row)
	var tag := Label.new()
	tag.text = "NAME"
	tag.add_theme_font_override("font", preload("res://fonts/Orbitron.ttf"))
	tag.add_theme_font_size_override("font_size", 14)
	tag.add_theme_color_override("font_color", Color(1, 1, 1, 0.5))
	tag.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(tag)
	var le := LineEdit.new()
	le.custom_minimum_size = Vector2(220, 44)
	le.max_length = MatchConfig.NAME_MAX_LENGTH
	le.placeholder_text = "Enter your name"
	le.text = MatchConfig.player_name
	le.add_theme_font_override("font", preload("res://fonts/Orbitron.ttf"))
	le.add_theme_font_size_override("font_size", 20)
	var empty := StyleBoxEmpty.new()
	for st in ["normal", "focus", "read_only"]:
		le.add_theme_stylebox_override(st, empty)
	le.add_theme_color_override("font_color", Color(1, 1, 1, 0.95))
	le.add_theme_color_override("font_uneditable_color", Color(1, 1, 1, 0.95))
	le.add_theme_color_override("font_placeholder_color", Color(1, 1, 1, 0.4))
	le.mouse_default_cursor_shape = Control.CURSOR_IBEAM
	le.text_submitted.connect(func(_t: String) -> void: le.release_focus())
	le.focus_exited.connect(_save_name)
	le.gui_input.connect(_on_name_edit_input)
	if _touch_name_input():
		le.editable = false
	row.add_child(le)
	# Kleiner Hinweis, dass man den Namen aendern kann (verschwindet beim Tippen).
	var hint := Label.new()
	hint.text = "EDIT"
	hint.add_theme_font_override("font", preload("res://fonts/Orbitron.ttf"))
	hint.add_theme_font_size_override("font_size", 12)
	hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
	hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(hint)
	le.focus_entered.connect(func() -> void: hint.visible = false)
	le.focus_exited.connect(func() -> void: hint.visible = true)
	add_child(bar)
	bar.reset_size()
	bar.pivot_offset = Vector2(bar.size.x, 0)
	_name_bar = bar
	name_edit = le
	_name_edit_hint = hint

func _save_name() -> void:
	MatchConfig.set_player_name(name_edit.text)
	name_edit.text = MatchConfig.player_name

var _last_name_prompt: int = -10000

func _touch_name_input() -> bool:
	return OS.has_feature("web") and UiScale.is_touch()

func _on_name_edit_input(event: InputEvent) -> void:
	if not _touch_name_input():
		return
	# Ein Antippen kommt als Touch UND als (nachgeahmter) Mausklick an - nur einmal fragen.
	if not (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT):
		return
	var now: int = Time.get_ticks_msec()
	if now - _last_name_prompt < 800:
		return
	_last_name_prompt = now
	var r: Variant = JavaScriptBridge.eval("prompt('Your name (max %d letters):', %s)" % [MatchConfig.NAME_MAX_LENGTH, JSON.stringify(name_edit.text)], true)
	if r is String:
		name_edit.text = MatchConfig.clean_name(r)
		_save_name()

## Dunkles Feld mit duenner weisser Kante, passend zu den Buttons.
func _style_link_box() -> void:
	_style_line_edit(room_link_edit)
	room_link_edit.select_all_on_focus = true

func _style_line_edit(le: LineEdit) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.05, 0.08, 0.92)
	sb.border_color = Color(1, 1, 1, 0.45)
	sb.set_border_width_all(2)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	le.add_theme_stylebox_override("normal", sb)
	le.add_theme_stylebox_override("read_only", sb)
	le.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	le.add_theme_color_override("font_uneditable_color", Color(1, 1, 1, 0.9))
	le.add_theme_color_override("font_placeholder_color", Color(1, 1, 1, 0.35))

func _on_search_failed(reason: String) -> void:
	_search_active = false
	_update_ai_fallback_label()
	if reason == "version_client_old":
		# Im Browser ist noch eine alte Version geladen -> Seite neu laden holt die neue.
		searching_label.text = "New version - reloading..."
		if OS.has_feature("web"):
			get_tree().create_timer(1.5).timeout.connect(func() -> void: JavaScriptBridge.eval("location.reload()"))
		return
	if reason == "version_server_old":
		searching_label.text = "The server is updating.\nPlease try again in 1-2 minutes."
		return
	var room_errors := {
		"room_not_found": "Room not found.\nMaybe the game already started.",
		"room_full": "This room is already full.",
		"room_expired": "The room expired.",
		"connection_lost": "Connection lost.",
	}
	if room_errors.has(reason):
		start_room_button.visible = false
		copy_link_button.visible = false
		room_link_edit.visible = false
		searching_label.text = room_errors[reason]
		search_cancel_button.text = "Back"
		return
	searching_label.text = "Search failed (%s). Try again?" % reason

## Bei match_found: eigene WebSocket-Verbindung zum zugewiesenen dedizierten Match-Server
## aufbauen (WebSocket statt ENet, damit das auch im Browser-Export funktioniert). Der
## Szenenwechsel passiert erst NACH erfolgreicher Verbindung, nicht schon beim Klick - so ist
## net_auth.gd's authenticate-RPC in Main.tscn garantiert sofort nutzbar.
func _on_match_found(host: String, port: int, slot: int, _team: String, token: String) -> void:
	Analytics.event("Online-Match", {"modus": MatchConfig.mode, "ki_plaetze": MatchConfig.online_ai_slots.size()})
	# Gegner gefunden -> kein KI-Match mehr.
	_search_active = false
	_update_ai_fallback_label()
	MatchConfig.online_server_host = host
	MatchConfig.online_server_port = port
	MatchConfig.online_slot = slot
	MatchConfig.online_token = token
	start_room_button.visible = false
	copy_link_button.visible = false
	room_link_edit.visible = false
	searching_label.text = "Connecting to match server..."

	var peer := WebSocketMultiplayerPeer.new()
	var err: Error = peer.create_client(NetConfig.match_server_url(host, port))
	if err != OK:
		searching_label.text = "Could not connect to the match server (error %d)." % err
		return
	multiplayer.multiplayer_peer = peer
	_connect_resolved = false
	multiplayer.connected_to_server.connect(_on_match_server_connected, CONNECT_ONE_SHOT)
	multiplayer.connection_failed.connect(_on_match_server_connect_failed, CONNECT_ONE_SHOT)
	var timeout := get_tree().create_timer(8.0)
	timeout.timeout.connect(_on_match_server_connect_timeout)

func _on_match_server_connected() -> void:
	_connect_resolved = true
	MatchConfig.session_kind = MatchConfig.SessionKind.ONLINE_CLIENT
	get_tree().change_scene_to_file("res://scenes/Main.tscn")

func _on_match_server_connect_failed() -> void:
	_connect_resolved = true
	searching_label.text = "Could not connect to the match server."

func _on_match_server_connect_timeout() -> void:
	if _connect_resolved:
		return
	_connect_resolved = true
	multiplayer.multiplayer_peer = null
	searching_label.text = "Timed out connecting to the match server."
