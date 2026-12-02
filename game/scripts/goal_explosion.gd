extends Node2D

## Kleiner einmaliger Partikelausbruch am Tor-Moment, loescht sich danach selbst.
@onready var particles: CPUParticles2D = $CPUParticles2D

func _ready() -> void:
	particles.emitting = true
	await get_tree().create_timer(particles.lifetime + 0.1).timeout
	queue_free()
