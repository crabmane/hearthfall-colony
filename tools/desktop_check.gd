extends Node

# Plays the game inside a finished desktop build. A finished build cannot run a
# test script, so tools/desktop_check.mjs loads this one through an override.cfg
# beside the program. tools/ is left out of every build.

const PLAY_MINUTES := 30.0
const PATIENCE_SECONDS := 150.0

var _out := OS.get_environment("DESKTOP_CHECK_OUT")
var _failures: Array[String] = []
var _answers: Array[String] = []
var _notes: Array[String] = []
var _main: Node
var _hud: Node
@onready var _sky: Node = get_node("/root/RealWorld")

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await _until(func(): return get_tree().current_scene != null and get_tree().current_scene.is_node_ready(), "the game opens")
	_main = get_tree().current_scene
	_hud = _main.hud
	if OS.get_environment("DESKTOP_CHECK_PART") == "return":
		await _play_again()
	else:
		await _play_first()

func _play_first() -> void:
	_check_art()
	_check(_hud.title_screen.visible, "the title screen shows")
	_check(_button(_hud.title_screen, "NO SAVED COLONY") != null, "a first start has nothing to continue")
	await _picture("title")
	_press(_hud.title_screen, "BEGIN A NEW COLONY")
	_main.sim.set_speed(4)
	if OS.get_environment("DESKTOP_CHECK_WEATHER") == "yes":
		await _until(func(): return _button(_hud, "USE REAL WEATHER") != null, "the game offers the real weather")
		await _picture("offer")
		_note_answers()
		_press(_hud, "USE REAL WEATHER")
		await _until(func(): return not _sky.busy, "the weather lookup ends")
		await _probe()
		_sky._http.timeout = 60.0
		_sky.refresh()
		await _until(func(): return not _sky.busy, "the second lookup ends")
	var start := _clock()
	await _until(func(): return _clock() - start >= PLAY_MINUTES, "the colony's clock runs")
	_main.sim.set_speed(0)
	await _picture("colony")
	# The window is closed from outside next, so the saving is the game's own.
	_report("first", {
		"clock": _hud.clock_label.text,
		"weather": {"arrived": _sky.has_live_weather(), "shown": _hud.weather_label.text, "problem": _sky.last_error, "answers": _answers, "notes": _notes},
		"colony": _colony(),
		"machine": _machine(),
	})
	if not _failures.is_empty():
		get_tree().quit(1)

func _play_again() -> void:
	var file := FileAccess.open(_out.path_join("first.json"), FileAccess.READ)
	var before: Dictionary = JSON.parse_string(file.get_as_text())["colony"]
	_press(_hud.title_screen, "CONTINUE COLONY")
	_main.sim.set_speed(0)
	# Through JSON like the first one, so whole numbers compare equal.
	var after: Dictionary = JSON.parse_string(JSON.stringify(_colony()))
	for key: String in ["day", "people", "resources", "buildings"]:
		_check(after[key] == before[key], "%s came back: %s, then %s" % [key, before[key], after[key]])
	_check(absf(after["minutes"] - before["minutes"]) < 1.0, "the time came back: %s, then %s" % [before["minutes"], after["minutes"]])
	await _picture("continued")
	var window := get_window()
	var full := func() -> bool: return window.mode == Window.MODE_FULLSCREEN
	_tap(KEY_F11)
	await _until(full, "F11 fills the screen")
	await _picture("full_screen")
	_tap(KEY_F11)
	await _until(func(): return not full.call(), "F11 goes back to a window")
	_tap(KEY_ESCAPE)
	await _until(func(): return _hud.pause_overlay.visible, "Escape opens the menu")
	await _picture("menu")
	_report("return", {})
	if _failures.is_empty():
		_press(_hud.pause_overlay, "SAVE AND QUIT")
	else:
		get_tree().quit(1)

# --- Helpers ----------------------------------------------------------------

func _check(passed: bool, what: String) -> void:
	if not passed:
		_failures.append(what)

func _until(done: Callable, what: String) -> void:
	var limit := Time.get_ticks_msec() + int(PATIENCE_SECONDS * 1000.0)
	while not done.call():
		if Time.get_ticks_msec() > limit:
			_failures.append(what)
			return
		await get_tree().process_frame

## How each question to the weather services ends, in Godot's own numbers.
func _note_answers() -> void:
	var start := Time.get_ticks_msec()
	_sky._http.request_completed.connect(func(result: int, code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
		_answers.append("result %d, code %d, after %.1f s" % [result, code, (Time.get_ticks_msec() - start) / 1000.0]))

# TEMPORARY: each step of a lookup on its own, with Godot's own network code.
func _probe() -> void:
	for host: String in ["ipwho.is", "api.open-meteo.com"]:
		var start := Time.get_ticks_msec()
		var addresses := IP.resolve_hostname_addresses(host, IP.TYPE_ANY)
		_notes.append("%s is %s, %d ms" % [host, addresses, Time.get_ticks_msec() - start])
		for address: String in addresses:
			await _probe_address(host, address)

func _probe_address(host: String, address: String) -> void:
	var path := "/?fields=success" if host == "ipwho.is" else "/v1/forecast?latitude=52.52&longitude=13.41&current=temperature_2m"
	var start := Time.get_ticks_msec()
	var tcp := StreamPeerTCP.new()
	var error := tcp.connect_to_host(address, 443)
	while tcp.get_status() == StreamPeerTCP.STATUS_CONNECTING and Time.get_ticks_msec() - start < 12000:
		await get_tree().process_frame
		tcp.poll()
	_notes.append("  %s: connect %d, status %d, %d ms" % [address, error, tcp.get_status(), Time.get_ticks_msec() - start])
	if tcp.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return
	start = Time.get_ticks_msec()
	var tls := StreamPeerTLS.new()
	error = tls.connect_to_stream(tcp, host)
	while tls.get_status() == StreamPeerTLS.STATUS_HANDSHAKING and Time.get_ticks_msec() - start < 12000:
		await get_tree().process_frame
		tls.poll()
	_notes.append("    secure %d, status %d, %d ms" % [error, tls.get_status(), Time.get_ticks_msec() - start])
	if tls.get_status() != StreamPeerTLS.STATUS_CONNECTED:
		return
	start = Time.get_ticks_msec()
	tls.put_data(("GET %s HTTP/1.1\r\nHost: %s\r\nUser-Agent: GodotEngine/4.7.2.stable (%s)\r\nAccept: application/json\r\nConnection: close\r\n\r\n" % [path, host, OS.get_name()]).to_utf8_buffer())
	var text := ""
	while text.is_empty() and tls.get_status() == StreamPeerTLS.STATUS_CONNECTED and Time.get_ticks_msec() - start < 12000:
		await get_tree().process_frame
		tls.poll()
		if tls.get_status() == StreamPeerTLS.STATUS_CONNECTED and tls.get_available_bytes() > 0:
			text = tls.get_utf8_string(mini(tls.get_available_bytes(), 200))
	_notes.append("    answer \"%s\", %d ms" % [text.get_slice("\r\n", 0), Time.get_ticks_msec() - start])

## Every picture and font the project lists has to be in the build and load.
func _check_art() -> void:
	var list := FileAccess.open(_out.path_join("art.json"), FileAccess.READ)
	if list == null:
		return
	for path: String in JSON.parse_string(list.get_as_text()):
		_check(ResourceLoader.exists("res://" + path) and load("res://" + path) != null, "missing from the build: " + path)

func _button(parent: Node, text: String) -> Button:
	for button: Button in parent.find_children("*", "Button", true, false):
		if button.text == text and button.is_visible_in_tree():
			return button
	return null

func _press(parent: Node, text: String) -> void:
	var button := _button(parent, text)
	_check(button != null and not button.disabled, "there is a working %s button" % text)
	if button != null:
		button.pressed.emit()

func _tap(key: Key) -> void:
	for down: bool in [true, false]:
		var event := InputEventKey.new()
		event.keycode = key
		event.physical_keycode = key
		event.pressed = down
		Input.parse_input_event(event)

func _clock() -> float:
	return _main.sim.absolute_day * 1440.0 + _main.sim.time_min

func _colony() -> Dictionary:
	return {
		"day": _main.sim.absolute_day,
		"minutes": _main.sim.time_min,
		"people": _main.sim.colonists.map(func(person: Dictionary) -> String: return str(person["name"])),
		"resources": _main.sim.resources,
		"buildings": _main.sim.buildings.size(),
	}

func _machine() -> Dictionary:
	return {
		"system": "%s %s" % [OS.get_name(), OS.get_version()],
		"processor": Engine.get_architecture_name(),
		"graphics": "%s (%s)" % [RenderingServer.get_video_adapter_name(), RenderingServer.get_current_rendering_driver_name()],
		"screen": str(DisplayServer.screen_get_size()),
		"window": str(get_window().size),
		"frames_per_second": Performance.get_monitor(Performance.TIME_FPS),
	}

func _picture(title: String) -> void:
	for i in 10:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	image.save_png(_out.path_join(title + ".png"))
	if image.get_width() > 1280:
		image.resize(1280, 1280 * image.get_height() / image.get_width(), Image.INTERPOLATE_LANCZOS)
	image.save_jpg(_out.path_join(title + ".jpg"), 0.8)

## Written under another name first, so it is never read half done.
func _report(part: String, facts: Dictionary) -> void:
	facts["failures"] = _failures
	var path := _out.path_join(part + ".json")
	var file := FileAccess.open(path + ".part", FileAccess.WRITE)
	file.store_string(JSON.stringify(facts, "\t"))
	file.close()
	DirAccess.rename_absolute(path + ".part", path)
