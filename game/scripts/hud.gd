extends CanvasLayer

signal replay_skip_requested
signal leave_game_requested
## Siegerbildschirm: "PLAY AGAIN" gedrueckt.
signal play_again_requested

@onready var scoreboard: Node2D = $Scoreboard
@onready var match_timer: Node2D = $MatchTimer
@onready var match_result_label: Label = $MatchResultLabel
@onready var countdown_label: Label = $CountdownLabel
@onready var charge_bar: ProgressBar = $ChargeBar
@onready var replay_skip_button: Button = $ReplaySkipButton
@onready var rec_indicator: Control = $RecIndicator
@onready var replay_frame: Node2D = $ReplayFrame
@onready var dash_indicator: Node2D = $DashIndicator
@onready var menu_button: Button = $MenuButton
@onready var leave_menu_panel: Panel = $LeaveMenuPanel
@onready var leave_game_button: Button = $LeaveMenuPanel/LeaveGameButton
@onready var menu_back_button: Button = $LeaveMenuPanel/MenuBackButton
@onready var options_button: Button = $LeaveMenuPanel/OptionsButton
@onready var options_panel: Panel = $OptionsPanel
@onready var controls_button: Button = $OptionsPanel/ControlsButton
@onready var options_back_button: Button = $OptionsPanel/OptionsBackButton
@onready var controls_panel: Panel = $ControlsPanel
@onready var controls_back_button: Button = $ControlsPanel/ControlsBackButton
@onready var stats_overlay: Panel = $StatsOverlay

## HUD ist fuer 1600x900 positioniert. In anderen Fenstergroessen (Browser!) werden die
## Elemente passend verschoben: Punktestand/Timer/Menues mittig, Menue-Button rechts oben,
## Replay-Elemente unten. Ball-/Dash-Anzeige und Statistik richten sich schon selbst aus.
const DESIGN_SIZE := Vector2(1600, 900)
var _design_positions: Dictionary = {}
## Menue-Ebenen mit grauem Hintergrund: Flaeche deckt das ganze Fenster ab, Inhalt bleibt mittig.
const FULLSCREEN_PANELS := ["LeaveMenuPanel", "OptionsPanel", "ControlsPanel"]
var _panel_child_positions: Dictionary = {}
## Auf dem Handy werden Punktestand, Uhr und Buttons vergroessert (siehe ui_scale.gd).
var _ui: float = 1.0
var _ui_menu: float = 1.0
## Siegerbildschirm (match_end_screen.gd), in _ready angelegt.
var end_screen: Control = null

func _ready() -> void:
	if not MatchConfig.showcase:
		for n in get_children():
			if n is Control or n is Node2D:
				_design_positions[n] = n.position
			if n.name in FULLSCREEN_PANELS:
				for c in n.get_children():
					if c is Control:
						_panel_child_positions[c] = n.position + c.position
		_relayout()
		get_viewport().size_changed.connect(_relayout)
	if not MatchConfig.showcase:
		var touch := Control.new()
		touch.name = "TouchControls"
		touch.set_script(preload("res://scripts/touch_controls.gd"))
		add_child(touch)
		end_screen = Control.new()
		end_screen.name = "MatchEndScreen"
		end_screen.set_script(preload("res://scripts/match_end_screen.gd"))
		add_child(end_screen)
		end_screen.ui_scale = _ui_menu
		end_screen.play_again_pressed.connect(func() -> void: play_again_requested.emit())
		end_screen.menu_pressed.connect(func() -> void: leave_game_requested.emit())
	match_result_label.visible = false
	replay_skip_button.visible = false
	# Offline 1v1: eigener Name statt "PLAYER" im Punktestand (online setzt das server_broadcast).
	if MatchConfig.session_kind == MatchConfig.SessionKind.OFFLINE and MatchConfig.mode == "1v1" \
			and not MatchConfig.showcase and not MatchConfig.player_name.is_empty():
		scoreboard.left_label = MatchConfig.player_name.to_upper()
	_style_skip_button()
	replay_skip_button.pressed.connect(_on_replay_skip_pressed)

	leave_menu_panel.visible = false
	options_panel.visible = false
	controls_panel.visible = false
	stats_overlay.visible = false
	menu_button.pressed.connect(_on_menu_button_pressed)
	leave_game_button.pressed.connect(func() -> void: leave_game_requested.emit())
	menu_back_button.pressed.connect(_hide_all_menu_panels)
	options_button.pressed.connect(_show_panel.bind(options_panel))
	options_back_button.pressed.connect(_show_panel.bind(leave_menu_panel))
	controls_button.pressed.connect(_on_controls_button_pressed)
	controls_back_button.pressed.connect(_show_panel.bind(options_panel))

## Enter/Numpad-Enter/Esc öffnet (und schließt, bei erneutem Drücken) das Menü - fest verdrahtet
## statt über ControlsManager, da es kein Gameplay-, sondern ein Menü-Shortcut ist. Zählt
## als "unhandled", damit ein aktives Rebind im Steuerung-Panel (das die Taste selbst zuerst
## per _input() abfängt) Vorrang hat.
func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_ESCAPE]:
			if end_screen and end_screen.visible:
				return
			_on_menu_button_pressed()

## Tab zeigt Tore/Vorlagen/Paraden/Ping, solange sie gehalten wird - bewusst in _input() statt
## _unhandled_input(): Tab wird sonst von Godots eingebauter Fokus-Weiterschaltung zwischen
## Buttons abgefangen, bevor es _unhandled_input() ueberhaupt erreicht.
func _input(event: InputEvent) -> void:
	if event is InputEventKey and not event.echo and event.physical_keycode == KEY_TAB:
		stats_overlay.visible = event.pressed
		if event.pressed:
			stats_overlay.refresh()
		get_viewport().set_input_as_handled()

func _process(_delta: float) -> void:
	if stats_overlay.visible:
		stats_overlay.refresh()
	# Im Spielmenue Punktestand/Uhr ausblenden - sonst ueberlappen sie (v.a. am Handy) den Titel.
	var menu_open: bool = leave_menu_panel.visible or options_panel.visible or controls_panel.visible
	# Siegerbildschirm: der zeigt den Endstand selbst - restliches HUD ausblenden.
	var ended: bool = end_screen != null and end_screen.visible
	scoreboard.visible = not menu_open and not ended
	match_timer.visible = not menu_open and not ended
	if ended:
		menu_button.visible = false
		dash_indicator.visible = false

func _on_menu_button_pressed() -> void:
	if leave_menu_panel.visible or options_panel.visible or controls_panel.visible:
		_hide_all_menu_panels()
	else:
		leave_menu_panel.visible = true

func _on_controls_button_pressed() -> void:
	if controls_panel.has_method("refresh"):
		controls_panel.refresh()
	_show_panel(controls_panel)

## Blendet genau eines der drei Menü-Panels ein, die anderen aus - sie belegen denselben
## Platz auf dem Bildschirm und sollen sich gegenseitig ausschliessen.
func _show_panel(panel: Panel) -> void:
	leave_menu_panel.visible = panel == leave_menu_panel
	options_panel.visible = panel == options_panel
	controls_panel.visible = panel == controls_panel

func _hide_all_menu_panels() -> void:
	leave_menu_panel.visible = false
	options_panel.visible = false
	controls_panel.visible = false

func set_score(player_score: int, ai_score: int) -> void:
	scoreboard.set_score(player_score, ai_score)

## Online: Beschriftung der beiden Seiten (z.B. "SPIELER 1" / "SPIELER 2").
func set_side_names(left_name: String, right_name: String) -> void:
	scoreboard.left_label = left_name
	scoreboard.right_label = right_name
	scoreboard.queue_redraw()

func set_match_time(seconds: float) -> void:
	match_timer.set_time_remaining(seconds)

func set_match_overtime_elapsed(seconds: float) -> void:
	match_timer.set_overtime_elapsed(seconds)

## left_won: hat die linke Seite des Punktestands gewonnen? local_won: hat man selbst gewonnen
## (null = wie left_won, offline steht man immer links). reason z.B. "OPPONENT LEFT".
func show_match_result(left_won: bool, local_won: Variant = null, reason: String = "") -> void:
	var winner: String = scoreboard.left_label if left_won else scoreboard.right_label
	if end_screen == null:
		# Doppeltes Leerzeichen: in der Orbitron-Schrift ist ein einzelnes kaum sichtbar.
		show_banner("%s  WINS!" % winner)
		return
	var won: bool = left_won if local_won == null else bool(local_won)
	var score: String = "%s   %d  :  %d   %s" % [scoreboard.left_label, scoreboard.player_score, scoreboard.ai_score, scoreboard.right_label]
	hide_banner()
	hide_countdown()
	_hide_all_menu_panels()
	replay_skip_button.visible = false
	end_screen.ui_scale = _ui_menu
	end_screen.show_result(winner, won, score, reason)

## Fuer grosse Ankuendigungstexte in der Dignitas-Schriftart (Orbitron) - z.B. "VERLÄNGERUNG!".
## Anders als show_countdown() (die nur fuer einzelne, riesige Ziffern gedacht ist und laengere
## Texte ueber den Bildschirmrand hinaus schieben wuerde).
func show_banner(text: String) -> void:
	match_result_label.text = text
	match_result_label.visible = true

func hide_banner() -> void:
	match_result_label.visible = false

func show_countdown(text: String) -> void:
	countdown_label.text = text
	countdown_label.visible = true

func hide_countdown() -> void:
	countdown_label.visible = false

func set_charge(ratio: float) -> void:
	charge_bar.value = ratio
	charge_bar.visible = ratio > 0.0

var _skip_voted: bool = false

## Offline: sofort ueberspringen. Online: Stimme abgeben - uebersprungen wird erst, wenn alle
## Spieler gedrueckt haben (server_broadcast.gd).
func _on_replay_skip_pressed() -> void:
	if MatchConfig.session_kind == MatchConfig.SessionKind.ONLINE_CLIENT:
		if _skip_voted:
			return
		_skip_voted = true
		replay_skip_button.disabled = true
		replay_skip_button.text = "WAITING..."
		var net: Node = get_node_or_null("../ServerBroadcast")
		if net and net.has_method("vote_skip"):
			net.vote_skip()
	else:
		replay_skip_requested.emit()

## Online: Stand der Stimmen anzeigen, z.B. "WARTE  1/2".
func set_skip_votes(count: int, total: int) -> void:
	var word: String = "WAITING" if _skip_voted else "SKIP"
	replay_skip_button.text = "%s  %d/%d" % [word, count, total]

func show_replay_skip() -> void:
	_skip_voted = false
	replay_skip_button.disabled = false
	replay_skip_button.text = "SKIP"
	replay_skip_button.visible = true

func hide_replay_skip() -> void:
	replay_skip_button.visible = false

func show_recording_badge() -> void:
	rec_indicator.visible = true
	replay_frame.show_frame()

func hide_recording_badge() -> void:
	rec_indicator.visible = false
	replay_frame.hide_frame()

## Ueberspringen-Button: Aussehen kommt aus dem gemeinsamen Theme (theme/main_theme.tres).
func _style_skip_button() -> void:
	replay_skip_button.text = "SKIP"
	replay_skip_button.size = Vector2(250, 44)
	replay_skip_button.add_theme_font_size_override("font_size", 16)
	if not MatchConfig.showcase:
		_place_replay_controls()

func hide_dash_indicator() -> void:
	dash_indicator.visible = false

func show_dash_indicator() -> void:
	dash_indicator.visible = true

func _relayout() -> void:
	var vis: Vector2 = get_viewport().get_visible_rect().size
	var extra: Vector2 = (vis - DESIGN_SIZE).max(Vector2.ZERO)
	var half: Vector2 = (extra / 2.0).round()
	var center: Vector2 = DESIGN_SIZE / 2.0
	_ui = UiScale.hud(get_viewport())
	_ui_menu = UiScale.menu(get_viewport())
	var f: float = _ui
	# Namen unter den Figuren ebenfalls vergroessern.
	if not is_equal_approx(BallUnit.name_scale, f):
		BallUnit.name_scale = f
		for u in get_tree().get_nodes_in_group("units"):
			u.queue_redraw()
	replay_frame.ui_scale = f
	if end_screen:
		end_screen.ui_scale = _ui_menu
	for n in _design_positions:
		var p: Vector2 = _design_positions[n]
		if n.name in FULLSCREEN_PANELS:
			n.position = Vector2.ZERO
			n.size = vis
			# Inhalt mittig, auf dem Handy um die Bildschirmmitte herum vergroessert.
			for c in n.get_children():
				if _panel_child_positions.has(c):
					c.scale = Vector2(_ui_menu, _ui_menu)
					c.position = center + half + (_panel_child_positions[c] - center) * _ui_menu
			continue
		match n.name:
			"Scoreboard", "MatchTimer":
				# Oben mittig; die Uhr rutscht mit, wenn der Punktestand groesser wird.
				n.scale = Vector2(f, f)
				n.position = Vector2(p.x + half.x, 14.0 + (p.y - 14.0) * f)
			"MenuButton":
				n.scale = Vector2(f, f)
				n.position = Vector2(vis.x - (DESIGN_SIZE.x - p.x) * f, p.y * f)
			"MatchResultLabel", "CountdownLabel":
				n.position = p + half
				n.pivot_offset = n.size / 2.0
				n.scale = Vector2(_ui_menu, _ui_menu)
			"BallIndicator":
				n.ui_scale = f
			"ReplaySkipButton", "RecIndicator", "DashIndicator", "StatsOverlay", "ReplayFrame":
				pass
			"ChargeBar":
				n.position = p + Vector2(half.x, extra.y)
			_:
				n.position = p + half
	_place_replay_controls()

## REC links und Ueberspringen rechts - beide genau mittig im unteren Balken des Replay-Rahmens.
func _place_replay_controls() -> void:
	var vis: Vector2 = get_viewport().get_visible_rect().size
	var f: float = _ui
	var cy: float = vis.y - replay_frame.bottom_height() / 2.0
	rec_indicator.scale = Vector2(f, f)
	replay_skip_button.scale = Vector2(f, f)
	rec_indicator.position = Vector2(32.0 * f, round(cy - rec_indicator.size.y * f / 2.0))
	replay_skip_button.position = Vector2(vis.x - (replay_skip_button.size.x + 40.0) * f, round(cy - replay_skip_button.size.y * f / 2.0))
