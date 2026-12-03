extends Node

## Spielt eine Liste von Recorder-Frames ab, indem Ball/Einheiten (die vorher per RigidBody2D
## freeze eingefroren sein muessen) direkt auf die aufgezeichneten Positionen gesetzt werden.
signal finished
## Wiedergabe hat den Tor-Moment erreicht (danach laufen die Spieler noch kurz weiter).
signal goal_reached

@export var playback_speed: float = 1.0

var _frames: Array = []
var _units: Array = []
var _football: Node = null
var _playing: bool = false
## Nach dem letzten Frame bleibt das Bild (Positionen + Kamera) stehen, bis game_manager.gd
## release() aufruft - sonst springen alle noch waehrend des Replay-Rahmens auf ihre echte Position.
var _holding: bool = false
var _elapsed: float = 0.0
var _start_time: float = 0.0
var _idx: int = 0
var _camera: Camera2D = null
var _goal_time: float = INF
var _goal_emitted: bool = false

func play(frames: Array, units: Array, football: Node, goal_time: float = INF) -> void:
	_goal_time = goal_time
	_goal_emitted = false
	if frames.size() < 2:
		finished.emit()
		return
	_frames = frames
	_units = units
	_football = football
	_start_time = frames[0].time
	_elapsed = 0.0
	_idx = 0
	_playing = true
	_holding = false
	_camera = get_viewport().get_camera_2d()
	_apply_frame(_frames[0])

func skip() -> void:
	if not _playing:
		return
	_playing = false
	_holding = true
	finished.emit()

## Wiederholung komplett vorbei (inkl. Standbild am Ende): Kamera wieder zum Spieler.
func release() -> void:
	_playing = false
	_holding = false
	_restore_camera()

## true, solange die Wiederholung (oder ihr Standbild am Ende) zu sehen ist.
func is_showing() -> bool:
	return _playing or _holding

func _physics_process(delta: float) -> void:
	if not _playing:
		return
	_elapsed += delta * playback_speed
	var target_time: float = _start_time + _elapsed
	while _idx < _frames.size() - 1 and _frames[_idx + 1].time <= target_time:
		_idx += 1
	_apply_frame(_frames[_idx])
	if not _goal_emitted and _frames[_idx].time >= _goal_time:
		_goal_emitted = true
		goal_reached.emit()
	if _idx >= _frames.size() - 1:
		_playing = false
		_holding = true
		finished.emit()

func _apply_frame(frame: Dictionary) -> void:
	if _football:
		_football.global_position = frame.football_pos
		_football.rotation = frame.football_rot
	for i in range(_units.size()):
		if i < frame.units.size():
			_units[i].global_position = frame.units[i].pos
			_units[i].rotation = frame.units[i].rot
	if _camera:
		_camera.global_position = frame.football_pos

## Setzt die Kamera zurueck in ihre normale, lokal zentrierte Position relativ zum Spieler,
## damit die gewoehnliche Spielerverfolgung danach wieder sauber greift.
func _restore_camera() -> void:
	if _camera:
		_camera.position = Vector2.ZERO
	_camera = null
