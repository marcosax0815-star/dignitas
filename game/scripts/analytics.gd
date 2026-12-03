class_name Analytics
extends RefCounted

## Ereignisse fuer die Besucherstatistik (Umami, siehe export_presets.cfg). Nur im Browser und nur
## auf der echten Seite (Umami zaehlt wegen data-domains nur dort). Bots/Crawler loesen diese
## Ereignisse nie aus - sie zeigen also, wie viele ECHTE Leute wirklich spielen.
static func event(event_name: String, data: Dictionary = {}) -> void:
	if not OS.has_feature("web"):
		return
	var js: String = "if (window.umami && window.umami.track) { window.umami.track(%s, %s); }" % [JSON.stringify(event_name), JSON.stringify(data)]
	JavaScriptBridge.eval(js, true)
