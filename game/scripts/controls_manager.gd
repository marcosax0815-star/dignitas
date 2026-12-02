extends Node

## Autoload. Registriert alle umbindbaren Aktionen zur Laufzeit (statt fest in project.godot),
## lädt gespeicherte Tastenbelegungen von der letzten Sitzung und stellt Rebind-Funktionen
## für die Optionen-UI bereit.

const SAVE_PATH: String = "user://controls.cfg"

## Aktion -> Anzeigename für die UI.
const ACTIONS: Dictionary = {
	"move_up": "Hoch",
	"move_down": "Runter",
	"move_left": "Links",
	"move_right": "Rechts",
	"shoot": "Schuss",
	"trap": "Annahme",
	"dash": "Dash",
}

const DEFAULT_KEYS: Dictionary = {
	"move_up": [KEY_W, KEY_UP],
	"move_down": [KEY_S, KEY_DOWN],
	"move_left": [KEY_A, KEY_LEFT],
	"move_right": [KEY_D, KEY_RIGHT],
	"dash": [KEY_SPACE],
}

const DEFAULT_MOUSE_BUTTONS: Dictionary = {
	"shoot": MOUSE_BUTTON_LEFT,
	"trap": MOUSE_BUTTON_RIGHT,
}

## Während eine Aktion gerade umgebunden wird, soll das Gameplay (Spielerbewegung, Schuss,
## Dash) die dafür genutzte Taste/Maustaste NICHT gleichzeitig auswerten.
var is_rebinding: bool = false

func _ready() -> void:
	_register_default_actions()
	load_bindings()

func _register_default_actions() -> void:
	for action in ACTIONS:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
	for action in DEFAULT_KEYS:
		if InputMap.action_get_events(action).is_empty():
			for keycode in DEFAULT_KEYS[action]:
				var ev := InputEventKey.new()
				ev.physical_keycode = keycode
				InputMap.action_add_event(action, ev)
	for action in DEFAULT_MOUSE_BUTTONS:
		if InputMap.action_get_events(action).is_empty():
			var ev := InputEventMouseButton.new()
			ev.button_index = DEFAULT_MOUSE_BUTTONS[action]
			InputMap.action_add_event(action, ev)

## Ersetzt ALLE bisherigen Belegungen der Aktion durch genau dieses eine Event und speichert
## sofort, damit die Wahl die nächste Sitzung übersteht.
func rebind(action: String, event: InputEvent) -> void:
	InputMap.action_erase_events(action)
	InputMap.action_add_event(action, event)
	save_bindings()

func save_bindings() -> void:
	var config := ConfigFile.new()
	for action in ACTIONS:
		var events: Array = InputMap.action_get_events(action)
		if events.is_empty():
			continue
		var event: InputEvent = events[0]
		if event is InputEventKey:
			config.set_value("controls", action, {"type": "key", "keycode": event.physical_keycode})
		elif event is InputEventMouseButton:
			config.set_value("controls", action, {"type": "mouse", "button": event.button_index})
	config.save(SAVE_PATH)

func load_bindings() -> void:
	var config := ConfigFile.new()
	if config.load(SAVE_PATH) != OK:
		return
	for action in ACTIONS:
		if not config.has_section_key("controls", action):
			continue
		var data: Dictionary = config.get_value("controls", action)
		var event: InputEvent = null
		if data.get("type") == "key":
			var key_event := InputEventKey.new()
			key_event.physical_keycode = data["keycode"]
			event = key_event
		elif data.get("type") == "mouse":
			var mouse_event := InputEventMouseButton.new()
			mouse_event.button_index = data["button"]
			event = mouse_event
		if event != null:
			InputMap.action_erase_events(action)
			InputMap.action_add_event(action, event)

## Menschenlesbarer Name der aktuell ersten Belegung einer Aktion (für die Rebind-Buttons).
func get_binding_text(action: String) -> String:
	var events: Array = InputMap.action_get_events(action)
	if events.is_empty():
		return "-"
	return events[0].as_text().strip_edges()

## Setzt alle Aktionen auf die eingebauten Standardwerte zurück.
func reset_to_defaults() -> void:
	for action in ACTIONS:
		InputMap.action_erase_events(action)
	_register_default_actions()
	save_bindings()
