extends Panel

## Baut die Umbinden-Liste dynamisch aus ControlsManager.ACTIONS auf (statt jede Zeile von
## Hand in der .tscn zu platzieren) und fängt beim Klick auf eine Zeile das nächste
## Tastatur-/Maus-Event ab, um die Aktion neu zu belegen.

@onready var rows_container: VBoxContainer = $RowsContainer

var _listening_action: String = ""
var _row_buttons: Dictionary = {}

func _ready() -> void:
	for action in ControlsManager.ACTIONS:
		_add_row(action)

func _add_row(action: String) -> void:
	var row := HBoxContainer.new()
	row.custom_minimum_size = Vector2(0, 56)

	var label := Label.new()
	label.text = ControlsManager.ACTIONS[action]
	label.custom_minimum_size = Vector2(240, 0)
	label.add_theme_font_size_override("font_size", 24)
	row.add_child(label)

	var button := Button.new()
	button.custom_minimum_size = Vector2(240, 48)
	button.add_theme_font_size_override("font_size", 22)
	button.text = ControlsManager.get_binding_text(action)
	button.pressed.connect(_on_rebind_pressed.bind(action, button))
	row.add_child(button)

	rows_container.add_child(row)
	_row_buttons[action] = button

func _on_rebind_pressed(action: String, button: Button) -> void:
	if _listening_action != "":
		return
	_listening_action = action
	ControlsManager.is_rebinding = true
	button.text = "..."

func _input(event: InputEvent) -> void:
	if _listening_action == "":
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var key_event := InputEventKey.new()
		key_event.physical_keycode = event.physical_keycode
		ControlsManager.rebind(_listening_action, key_event)
		_finish_listening()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed:
		var mouse_event := InputEventMouseButton.new()
		mouse_event.button_index = event.button_index
		ControlsManager.rebind(_listening_action, mouse_event)
		_finish_listening()
		get_viewport().set_input_as_handled()

func _finish_listening() -> void:
	var button: Button = _row_buttons[_listening_action]
	button.text = ControlsManager.get_binding_text(_listening_action)
	_listening_action = ""
	ControlsManager.is_rebinding = false

## Aktualisiert alle Button-Texte, falls sich seit dem letzten Anzeigen etwas geändert hat.
func refresh() -> void:
	for action in _row_buttons:
		_row_buttons[action].text = ControlsManager.get_binding_text(action)
