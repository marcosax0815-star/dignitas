extends Control

## Siegerbildschirm am Matchende - gleicher Look wie der Replay-Rahmen (dunkle Balken, helle
## Akzentlinien, schraege Kanten), aber ueber den ganzen Bildschirm:
##   - Bildschirm wird abgedunkelt, oben/unten gleiten Kino-Balken herein ("FULL TIME")
##   - quer durch die Mitte faehrt ein breites Band mit "VICTORY"/"DEFEAT" und "<NAME>  WINS!"
##     (mit vorbeiziehenden Speed-Lines und einem Glanz, der ab und zu darueber laeuft)
##   - darunter der Endstand und zwei Buttons: PLAY AGAIN und MENU
## hud.gd ruft show_result() auf und reicht die Button-Signale weiter.

signal play_again_pressed
signal menu_pressed

const FONT: FontFile = preload("res://fonts/Orbitron.ttf")
const OUTER := Color(0.02, 0.025, 0.04, 0.97)
const INNER := Color(0.04, 0.05, 0.08, 0.94)
const ACCENT := Color(1, 1, 1, 0.9)

## Vergroesserung auf dem Handy (setzt hud.gd).
var ui_scale: float = 1.0

var _t: float = 0.0
var _winner_text: String = ""
var _tag_text: String = ""
var _won: bool = true
var _score_text: String = ""
var _reason: String = ""
var _lines: Array = []
var _play_btn: Button
var _menu_btn: Button

func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	_play_btn = _make_button("PLAY AGAIN")
	_play_btn.pressed.connect(func() -> void: play_again_pressed.emit())
	_menu_btn = _make_button("MENU")
	_menu_btn.pressed.connect(func() -> void: menu_pressed.emit())
	# Speed-Lines im Band (fest "zufaellig", damit es immer gleich aussieht).
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	for i in range(16):
		_lines.append({"y": rng.randf_range(-0.42, 0.42), "len": rng.randf_range(90.0, 320.0),
			"speed": rng.randf_range(700.0, 1500.0), "off": rng.randf_range(0.0, 3000.0), "a": rng.randf_range(0.06, 0.16)})

func _make_button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 24)
	b.size = Vector2(300, 70)
	b.pivot_offset = b.size / 2.0
	b.modulate.a = 0.0
	add_child(b)
	return b

## winner_text z.B. "MARCO" - won: hat der eigene Spieler/das eigene Team gewonnen?
func show_result(winner_text: String, won: bool, score_text: String, reason: String = "") -> void:
	_winner_text = "%s  WINS!" % winner_text
	_won = won
	_tag_text = "V I C T O R Y" if won else "D E F E A T"
	_score_text = score_text
	_reason = reason
	_t = 0.0
	position = Vector2.ZERO
	size = get_viewport().get_visible_rect().size
	visible = true
	_play_btn.disabled = false
	_menu_btn.disabled = false

func set_reason(reason: String) -> void:
	_reason = reason

func _process(delta: float) -> void:
	if not visible:
		return
	_t += delta
	var vis: Vector2 = get_viewport().get_visible_rect().size
	position = Vector2.ZERO
	size = vis
	# Buttons unter dem Band, nebeneinander, blenden nach dem Text ein.
	var u: float = ui_scale
	var c: Vector2 = vis / 2.0
	var y: float = c.y + 200.0 * u
	var gap: float = 40.0 * u
	for pair in [[_play_btn, -1.0], [_menu_btn, 1.0]]:
		var b: Button = pair[0]
		b.scale = Vector2(u, u)
		var bx: float = c.x + pair[1] * (gap / 2.0 + b.size.x * u / 2.0)
		b.position = Vector2(bx, y) - b.size / 2.0
		b.modulate.a = clampf((_t - 0.75) / 0.3, 0.0, 1.0)
	queue_redraw()

static func _ease_out(x: float) -> float:
	x = clampf(x, 0.0, 1.0)
	return 1.0 - pow(1.0 - x, 3.0)

func _draw() -> void:
	var vis: Vector2 = size
	if vis.x <= 0.0 or vis.y <= 0.0:
		return
	var u: float = ui_scale
	var c: Vector2 = vis / 2.0
	var fade: float = _ease_out(_t / 0.4)

	# Abdunkeln
	draw_rect(Rect2(Vector2.ZERO, vis), Color(0.01, 0.012, 0.02, 0.68 * fade))

	# --- Kino-Balken oben/unten ---
	var bars: float = _ease_out(_t / 0.45)
	var top_h: float = 70.0 * u
	var bot_h: float = 70.0 * u
	var tab_w: float = 230.0 * u
	var tab_d: float = 34.0 * u
	var sl: float = 24.0 * u
	var ty: float = -(top_h + tab_d + 10.0) * (1.0 - bars)
	_draw_bar(PackedVector2Array([
		Vector2(0, top_h + ty), Vector2(c.x - tab_w - sl, top_h + ty), Vector2(c.x - tab_w, top_h + tab_d + ty),
		Vector2(c.x + tab_w, top_h + tab_d + ty), Vector2(c.x + tab_w + sl, top_h + ty), Vector2(vis.x, top_h + ty)]), ty, true)
	_text_center("FULL TIME", Vector2(c.x, (top_h + tab_d) * 0.55 + ty + 9.0 * u), roundi(22 * u), Color(1, 1, 1, 0.92 * bars))
	var by: float = vis.y - bot_h + (bot_h + 10.0) * (1.0 - bars)
	_draw_bar(PackedVector2Array([
		Vector2(0, by), Vector2(vis.x, by)]), vis.y + (bot_h + 10.0) * (1.0 - bars), false)

	# --- Band quer durch die Mitte (faehrt von links herein) ---
	var band_in: float = _ease_out((_t - 0.1) / 0.45)
	var band_h: float = 230.0 * u
	var band_cy: float = c.y - 40.0 * u
	var shift: float = -(vis.x + 200.0) * (1.0 - band_in)
	var top_y: float = band_cy - band_h / 2.0
	var bot_y: float = band_cy + band_h / 2.0
	var sk: float = 40.0 * u
	var band := PackedVector2Array([
		Vector2(-60 + shift + sk, top_y), Vector2(vis.x + 60 + shift + sk, top_y),
		Vector2(vis.x + 60 + shift - sk, bot_y), Vector2(-60 + shift - sk, bot_y)])
	draw_polygon(band, PackedColorArray([INNER, INNER, OUTER, OUTER]))
	# Speed-Lines
	for l in _lines:
		var ly: float = band_cy + l.y * band_h
		var lx: float = fmod(l.off + _t * l.speed, vis.x + l.len + 400.0) - l.len - 200.0 + shift
		draw_line(Vector2(lx, ly), Vector2(lx + l.len * u, ly), Color(1, 1, 1, l.a * band_in), maxf(1.0, 1.5 * u), true)
	# Glanz, der alle 2.8 s ueber das Band laeuft
	var shine_p: float = fmod(_t - 0.9, 2.8)
	if _t > 0.9 and shine_p < 0.9:
		var sx: float = lerpf(-300.0, vis.x + 300.0, shine_p / 0.9)
		var sw: float = 120.0 * u
		draw_polygon(PackedVector2Array([
			Vector2(sx + sk * 2.0, top_y), Vector2(sx + sw + sk * 2.0, top_y),
			Vector2(sx + sw - sk * 2.0, bot_y), Vector2(sx - sk * 2.0, bot_y)]),
			PackedColorArray([Color(1, 1, 1, 0.07)]))
	# Akzentlinien oben/unten am Band (+ Doppellinie)
	var lw: float = 2.5 * maxf(1.0, u * 0.9)
	draw_line(Vector2(-60 + shift + sk, top_y), Vector2(vis.x + 60 + shift + sk, top_y), ACCENT, lw, true)
	draw_line(Vector2(-60 + shift - sk, bot_y), Vector2(vis.x + 60 + shift - sk, bot_y), ACCENT, lw, true)
	draw_line(Vector2(-60 + shift, top_y + 8.0 * u), Vector2(vis.x * 0.3 + shift, top_y + 8.0 * u), Color(1, 1, 1, 0.3), 1.5, true)
	draw_line(Vector2(vis.x * 0.7 + shift, bot_y - 8.0 * u), Vector2(vis.x + 60 + shift, bot_y - 8.0 * u), Color(1, 1, 1, 0.3), 1.5, true)

	# --- Texte im Band ---
	var txt_in: float = _ease_out((_t - 0.35) / 0.35)
	var tag_col := Color(1, 1, 1, (0.95 if _won else 0.6) * txt_in)
	var tag_fs: int = roundi(24 * u)
	var tag_y: float = top_y + 50.0 * u
	var tw: float = _text_center(_tag_text, Vector2(c.x, tag_y), tag_fs, tag_col)
	# kleine Linien links/rechts vom VICTORY/DEFEAT
	var gap_x: float = tw / 2.0 + 22.0 * u
	draw_line(Vector2(c.x - gap_x - 90.0 * u, tag_y - tag_fs * 0.35), Vector2(c.x - gap_x, tag_y - tag_fs * 0.35), tag_col, 2.0, true)
	draw_line(Vector2(c.x + gap_x, tag_y - tag_fs * 0.35), Vector2(c.x + gap_x + 90.0 * u, tag_y - tag_fs * 0.35), tag_col, 2.0, true)
	# Sieger gross, kommt mit kleinem "Pop" (etwas groesser -> normal)
	var pop: float = 1.0 + 0.35 * (1.0 - txt_in)
	var win_fs: int = roundi(80 * u)
	var max_w: float = vis.x - 80.0
	var ww: float = FONT.get_string_size(_winner_text, HORIZONTAL_ALIGNMENT_LEFT, -1, win_fs).x
	if ww > max_w and max_w > 0.0:
		win_fs = maxi(8, int(win_fs * max_w / ww))
	var win_pos := Vector2(c.x, band_cy + 38.0 * u)
	draw_set_transform(win_pos, 0.0, Vector2(pop, pop))
	_text_center(_winner_text, Vector2.ZERO, win_fs, Color(1, 1, 1, txt_in))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# Endstand + Grund (z.B. "OPPONENT LEFT") unter dem Band
	var info_in: float = _ease_out((_t - 0.55) / 0.35)
	_text_center(_score_text, Vector2(c.x, bot_y + 52.0 * u), roundi(30 * u), Color(1, 1, 1, 0.9 * info_in))
	if not _reason.is_empty():
		_text_center(_reason, Vector2(c.x, top_y - 22.0 * u), roundi(18 * u), Color(1, 1, 1, 0.7 * info_in))

## Kino-Balken wie im Replay: Flaeche zwischen Bildschirmrand und Innenkante, helle Linie innen.
func _draw_bar(edge: PackedVector2Array, screen_y: float, is_top: bool) -> void:
	var pts := PackedVector2Array()
	var cols := PackedColorArray()
	pts.append(Vector2(0.0, screen_y))
	cols.append(OUTER)
	for p in edge:
		pts.append(p)
		cols.append(INNER)
	pts.append(Vector2(edge[edge.size() - 1].x, screen_y))
	cols.append(OUTER)
	draw_polygon(pts, cols)
	draw_polyline(edge, ACCENT, 2.5, true)
	var off: float = (6.0 if is_top else -6.0) * ui_scale
	var w: float = edge[edge.size() - 1].x
	draw_line(Vector2(24.0, edge[0].y + off), Vector2(w * 0.18, edge[0].y + off), Color(1, 1, 1, 0.35), 1.5, true)
	draw_line(Vector2(w - 24.0, edge[0].y + off), Vector2(w * 0.82, edge[0].y + off), Color(1, 1, 1, 0.35), 1.5, true)

## Text zentriert um pos (pos.y = Grundlinie); gibt die Breite zurueck.
func _text_center(text: String, pos: Vector2, fs: int, col: Color) -> float:
	var w: float = FONT.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	draw_string(FONT, Vector2(pos.x - w / 2.0, pos.y), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
	return w
