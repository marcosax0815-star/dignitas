extends Camera2D

## Verhindert schwarze Raender in beliebig grossen Fenstern (v.a. im Browser): ist der
## sichtbare Ausschnitt breiter/hoeher als der erlaubte Kamerabereich (limit_*), wird
## automatisch gerade so weit reingezoomt, dass nie etwas ausserhalb davon zu sehen ist.
## Auf normalen 16:9-Bildschirmen bleibt der eingestellte Zoom unveraendert.

var _base_zoom: float = 1.0

func _ready() -> void:
	_base_zoom = zoom.x

func _process(_delta: float) -> void:
	if not is_current():
		return
	var view: Vector2 = get_viewport_rect().size
	var allowed := Vector2(limit_right - limit_left, limit_bottom - limit_top)
	if allowed.x <= 0.0 or allowed.y <= 0.0:
		return
	var z: float = maxf(_base_zoom, maxf(view.x / allowed.x, view.y / allowed.y))
	if not is_equal_approx(z, zoom.x):
		zoom = Vector2(z, z)
