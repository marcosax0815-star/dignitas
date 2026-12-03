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

@onready var searching_panel: Panel = $SearchingPanel
@onready var searching_label: Label = $SearchingPanel/SearchingLabel
@onready var search_cancel_button: Button = $SearchingPanel/SearchCancelButton
@onready var ai_fallback_label: Label = $SearchingPanel/AiFallbackLabel

## Link zum Dignitas-Discord (Button unten rechts auf der Startseite).
const DISCORD_URL: String = "https://discord.gg/dmxEjAyRwW"
var _discord_button: TextureButton = null

## Wird so lange kein Gegner gefunden, geht es automatisch gegen die KI los (gleicher Modus).
const AI_FALLBACK_SECONDS: float = 30.0
## Restzeit bis zum KI-Match (Anzeige) und ob gerade gesucht wird.
var _ai_fallback_left: float = -1.0
var _search_active: bool = false
@onready var matchmaking_client: Node = $MatchmakingClient

## Verhindert, dass ein spaeter noch feuernder Verbindungs-Timeout nach einer bereits
## erfolgreichen Verbindung faelschlich einen Fehler anzeigt.
var _connect_resolved: bool = false

func _ready() -> void:
	_create_discord_button()
	mode_panel.visible = false
	options_panel.visible = false
	controls_panel.visible = false
	mp_mode_panel.visible = false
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
	search_cancel_button.pressed.connect(_on_search_cancel_pressed)

	matchmaking_client.search_status.connect(_on_search_status)
	matchmaking_client.match_found.connect(_on_match_found)
	matchmaking_client.search_failed.connect(_on_search_failed)
	matchmaking_client.no_match.connect(_start_ai_fallback)

	_relayout()
	get_viewport().size_changed.connect(_relayout)

	# Ohne laufenden Online-Server wuerde der Multiplayer-Button nur ins Leere verbinden -
	# deshalb gesperrt, bis NetConfig.ONLINE_ENABLED gesetzt ist.
	if not NetConfig.ONLINE_ENABLED:
		multiplayer_button.disabled = true
		multiplayer_button.text = "Multiplayer (bald)"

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
		elif child is Control and child != background and child != _discord_button:
			child.position += delta
	_layout_offset = new_offset
	if _discord_button:
		_discord_button.position = visible_size - _discord_button.size - Vector2(36, 32)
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
	b.tooltip_text = "Zu unserem Discord"
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.pressed.connect(func() -> void: OS.shell_open(DISCORD_URL))
	b.mouse_entered.connect(func() -> void:
		b.modulate = Color(1.15, 1.15, 1.15)
		b.scale = Vector2(1.08, 1.08))
	b.mouse_exited.connect(func() -> void:
		b.modulate = Color(1, 1, 1)
		b.scale = Vector2.ONE)
	add_child(b)
	_discord_button = b

func _hide_front_buttons() -> void:
	title_label.visible = false
	play_offline_button.visible = false
	multiplayer_button.visible = false
	options_button.visible = false

func _show_front_buttons() -> void:
	title_label.visible = true
	play_offline_button.visible = true
	multiplayer_button.visible = true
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
	mp_mode_panel.visible = false
	searching_label.text = "Verbinde..."
	searching_panel.visible = true
	_ai_fallback_left = AI_FALLBACK_SECONDS
	_search_active = true
	_update_ai_fallback_label()
	matchmaking_client.start_search(mode)

func _process(delta: float) -> void:
	if not _search_active or not searching_panel.visible:
		return
	_ai_fallback_left -= delta
	# Der Server entscheidet nach 30 s (2v2: wer sonst noch sucht, spielt mit; sonst KI).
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
		ai_fallback_label.text = "In %d Sekunden: wer gerade sucht, spielt zusammen gegen die KI" % secs
	else:
		ai_fallback_label.text = "Kein Gegner? In %d Sekunden spielst du gegen die KI" % secs

## Kein Gegner (Server meldet "no_match", oder er antwortet nicht): Suche beenden und ein normales
## Offline-Match gegen die KI starten.
func _start_ai_fallback() -> void:
	if not _search_active or not searching_panel.visible:
		return
	_search_active = false
	matchmaking_client.cancel_search()
	searching_label.text = "Kein Gegner gefunden - Spiel gegen die KI"
	ai_fallback_label.text = ""
	await get_tree().create_timer(1.0).timeout
	if not is_inside_tree():
		return
	_on_mode_selected(MatchConfig.mode)

func _on_search_status(text: String) -> void:
	searching_label.text = text

func _on_search_cancel_pressed() -> void:
	_search_active = false
	_update_ai_fallback_label()
	matchmaking_client.cancel_search()
	searching_panel.visible = false
	_show_front_buttons()

func _on_search_failed(reason: String) -> void:
	_search_active = false
	_update_ai_fallback_label()
	if reason == "version_client_old":
		# Im Browser ist noch eine alte Version geladen -> Seite neu laden holt die neue.
		searching_label.text = "Neue Version - Seite wird neu geladen..."
		if OS.has_feature("web"):
			get_tree().create_timer(1.5).timeout.connect(func() -> void: JavaScriptBridge.eval("location.reload()"))
		return
	if reason == "version_server_old":
		searching_label.text = "Server wird gerade aktualisiert.\nBitte in 1-2 Minuten nochmal versuchen."
		return
	searching_label.text = "Fehler bei der Suche (%s). Nochmal versuchen?" % reason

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
	searching_label.text = "Verbinde mit Match-Server..."

	var peer := WebSocketMultiplayerPeer.new()
	var err: Error = peer.create_client(NetConfig.match_server_url(host, port))
	if err != OK:
		searching_label.text = "Verbindung zum Match-Server fehlgeschlagen (Fehler %d)." % err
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
	searching_label.text = "Verbindung zum Match-Server fehlgeschlagen."

func _on_match_server_connect_timeout() -> void:
	if _connect_resolved:
		return
	_connect_resolved = true
	multiplayer.multiplayer_peer = null
	searching_label.text = "Zeitüberschreitung beim Verbinden zum Match-Server."
