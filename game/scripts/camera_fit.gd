extends Camera2D

## Kamera fuer den Spieler:
## - Normalerweise endet der sichtbare Bereich knapp hinter den Spielfeldlinien (keine grossen
##   schwarzen Flaechen neben dem Feld, z.B. beim Anstoss).
## - Laeuft der Spieler selbst in den Bereich neben dem Feld (dort darf er laufen, nur der Ball
##   nicht), weitet sich der Kamerabereich weich mit, damit er nie aus dem Bild verschwindet.
## - In sehr breiten/hohen Fenstern (Browser!) wird automatisch gerade so weit reingezoomt,
##   dass nie etwas ausserhalb des erlaubten Bereichs zu sehen ist.

## Wie viel Platz um den Spieler sichtbar bleiben soll, wenn er neben dem Feld laeuft.
@export var follow_padding: Vector2 = Vector2(260.0, 200.0)

var _base_zoom: float = 1.0
var _base_left: int = 0
var _base_top: int = 0
var _base_right: int = 0
var _base_bottom: int = 0

func _ready() -> void:
	_base_zoom = zoom.x
	_base_left = limit_left
	_base_top = limit_top
	_base_right = limit_right
	_base_bottom = limit_bottom
	limit_smoothed = true

func _process(_delta: float) -> void:
	if not is_current():
		return
	var owner_node: Node2D = get_parent() as Node2D
	if owner_node:
		var p: Vector2 = owner_node.global_position
		limit_left = mini(_base_left, int(p.x - follow_padding.x))
		limit_right = maxi(_base_right, int(p.x + follow_padding.x))
		limit_top = mini(_base_top, int(p.y - follow_padding.y))
		limit_bottom = maxi(_base_bottom, int(p.y + follow_padding.y))
	var view: Vector2 = get_viewport_rect().size
	var allowed := Vector2(limit_right - limit_left, limit_bottom - limit_top)
	if allowed.x <= 0.0 or allowed.y <= 0.0:
		return
	var z: float = maxf(_base_zoom, maxf(view.x / allowed.x, view.y / allowed.y))
	if not is_equal_approx(z, zoom.x):
		zoom = Vector2(z, z)
