extends Node

## Wie viele Sekunden Vergangenheit staendig im Ringpuffer gehalten werden.
@export var buffer_duration: float = 7.0

## Waehrend recording=false wird nichts aufgezeichnet (z.B. waehrend ein Replay selbst laeuft -
## sonst wuerde der Recorder die Replay-Wiedergabe faelschlich als echtes Spielgeschehen
## mitschneiden).
var recording: bool = true

var _football: Node = null
var _elapsed: float = 0.0
var _frames: Array = []

func _ready() -> void:
	_football = get_tree().get_first_node_in_group("football")

func _physics_process(delta: float) -> void:
	if not recording or _football == null:
		return
	_elapsed += delta

	var unit_data: Array = []
	for u in get_tree().get_nodes_in_group("units"):
		unit_data.append({"pos": u.global_position, "rot": u.rotation})

	_frames.append({
		"time": _elapsed,
		"football_pos": _football.global_position,
		"football_rot": _football.rotation,
		"units": unit_data,
	})

	while _frames.size() > 1 and _elapsed - _frames[0].time > buffer_duration:
		_frames.pop_front()

## Liefert die aufgezeichneten Frames der letzten `duration` Sekunden, chronologisch.
func get_recent_frames(duration: float) -> Array:
	var cutoff: float = _elapsed - duration
	var result: Array = []
	for f in _frames:
		if f.time >= cutoff:
			result.append(f)
	return result

## Die aktuelle, stabile Reihenfolge der Einheiten, in der auch die Frame-Daten abgelegt sind.
func get_current_units() -> Array:
	return get_tree().get_nodes_in_group("units")
