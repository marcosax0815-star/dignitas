extends Node2D

## Hintergrund waehrend eines Matches (Spielfeld und aussen herum): dunkles Blau-Schwarz mit
## feinem Punktraster (shaders/dot_grid.gdshader). Liegt ganz hinten (z_index), deckt eine
## grosse Flaeche ab, damit auch bei weitem Herauszoomen kein Rand zu sehen ist.
## Im Showcase-Modus (TikTok-Aufnahmen) bleibt der Hintergrund wie bisher schwarz.

const SHADER: Shader = preload("res://shaders/dot_grid.gdshader")
const HALF_EXTENT: float = 20000.0

func _ready() -> void:
	if MatchConfig.showcase:
		queue_free()
		return
	z_index = -100
	var rect := ColorRect.new()
	rect.position = Vector2(-HALF_EXTENT, -HALF_EXTENT)
	rect.size = Vector2(HALF_EXTENT * 2.0, HALF_EXTENT * 2.0)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := ShaderMaterial.new()
	mat.shader = SHADER
	rect.material = mat
	add_child(rect)
