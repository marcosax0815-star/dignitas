class_name UiScale

## Auf dem Handy wird das ganze Spiel (1600x900) auf ca. 850x390 Pixel verkleinert - Punktestand,
## Uhr und Buttons waeren dort winzig. Diese Helfer sagen, wie stark solche Elemente auf
## Touch-Geraeten vergroessert werden (Desktop: immer 1.0, dort aendert sich nichts).

## Wie viele Bildschirm-Pixel (CSS-Pixel im Browser) eine Spiel-Einheit gerade hat.
## Desktop-Vollbild ~1.0, Handy quer ~0.43, Tablet ~0.9.
static func px_per_unit(vp: Viewport) -> float:
	var vis: Vector2 = vp.get_visible_rect().size
	if vis.x <= 0.0 or vis.y <= 0.0:
		return 1.0
	if OS.has_feature("web"):
		var w: Variant = JavaScriptBridge.eval("window.innerWidth", true)
		var h: Variant = JavaScriptBridge.eval("window.innerHeight", true)
		if (w is int or w is float) and (h is int or h is float) and float(w) > 0.0 and float(h) > 0.0:
			return minf(float(w) / vis.x, float(h) / vis.y)
		return 1.0
	var win: Vector2 = Vector2(DisplayServer.window_get_size()) / maxf(DisplayServer.screen_get_scale(), 1.0)
	return minf(win.x / vis.x, win.y / vis.y)

## Handy/Tablet (Finger statt Maus)?
static func is_touch() -> bool:
	if OS.has_feature("web"):
		var r: Variant = JavaScriptBridge.eval("(window.matchMedia && matchMedia('(pointer: coarse)').matches) ? 1 : 0", true)
		return (r is int or r is float) and int(r) == 1
	return DisplayServer.is_touchscreen_available()

## Faktor fuer das Spiel-HUD (Punktestand, Uhr, Menue-/Skip-Button, Replay-Rahmen).
static func hud(vp: Viewport) -> float:
	if not is_touch():
		return 1.0
	return clampf(0.7 / px_per_unit(vp), 1.0, 1.8)

## Faktor fuer Menues (mehr Inhalt uebereinander - darf nicht ueber den Rand wachsen).
static func menu(vp: Viewport) -> float:
	return minf(hud(vp), 1.25)
