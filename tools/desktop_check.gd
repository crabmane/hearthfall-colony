extends Node

# Plays the game inside a finished desktop build. A finished build cannot run a
# test script, so tools/desktop_check.mjs loads this one through an override.cfg
# beside the program. tools/ is left out of every build.

const PLAY_MINUTES := 30.0
const PATIENCE_SECONDS := 300.0

var _out := OS.get_environment("DESKTOP_CHECK_OUT")
var _failures: Array[String] = []
var _answers: Array[String] = []
var _main: Node
var _hud: Node
@onready var _sky: Node = get_node("/root/RealWorld")
@onready var _mind: Node = get_node("/root/LocalMind")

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
	var has_model := false
	if OS.get_environment("DESKTOP_CHECK_MINDS") == "yes":
		has_model = await _turn_on_minds()
	_press(_hud.title_screen, "BEGIN A NEW COLONY")
	_main.sim.set_speed(4)
	var start := _clock()
	await _until(func(): return _clock() - start >= PLAY_MINUTES, "the colony's clock runs")
	var machine := _machine()
	if OS.get_environment("DESKTOP_CHECK_WEATHER") == "yes":
		await _until(func(): return _button(_hud, "USE REAL WEATHER") != null, "the game offers the real weather")
		_note_answers()
		# The lookup moves on once a frame. Without a graphics card a frame can take a
		# second, and the services hang up on anyone that slow. So nothing is drawn now.
		RenderingServer.render_loop_enabled = false
		_press(_hud, "USE REAL WEATHER")
		# A try that gets no answer is made again within seconds, so wait for that too.
		await _until(func(): return not _sky.busy and _sky.next_refresh_seconds() > _sky.RETRY_SECONDS[0], "the weather lookup ends")
		RenderingServer.render_loop_enabled = true
	var thought := await _first_thought() if has_model else ""
	_main.sim.set_speed(0)
	await _picture("colony")
	# The window is closed from outside next, so the saving is the game's own.
	_report("first", {
		"clock": _hud.clock_label.text,
		"weather": {"arrived": _sky.has_live_weather(), "shown": _hud.weather_label.text, "problem": _sky.last_error, "answers": _answers},
		"minds": {"thought": thought, "seconds": _mind.answer_seconds, "problem": _mind.last_error},
		"colony": _colony(),
		"machine": machine,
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
	for key: String in ["day", "people", "characters", "ai_colonists", "resources", "buildings"]:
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

# --- AI colonists -----------------------------------------------------------

## What a player does to get them. Ollama has to be running already. Gives whether
## there is a model to think with.
func _turn_on_minds() -> bool:
	var screen: Control = _hud.mind_screen.root
	_press(_hud.title_screen, "AI COLONISTS")
	_press(screen, "SMALL")
	_press(screen, "MINDS OF THEIR OWN")
	var settled := func() -> bool: return _mind.state in [_mind.STATE_READY, _mind.STATE_NO_MODEL]
	await _until(settled, "the game finds Ollama")
	if _mind.state == _mind.STATE_NO_MODEL:
		_press(screen, "DOWNLOAD, ABOUT 1.3 GB")
		await _until(settled, "the download ends")
	await _picture("ai_colonists")
	_press(screen, "CLOSE")
	return _mind.state == _mind.STATE_READY

## Waits until somebody starts on a move the model picked for them, and says why.
func _first_thought() -> String:
	# Without a graphics card, drawing takes the processor that the model needs.
	RenderingServer.render_loop_enabled = false
	_main.sim.set_speed(1)
	await _until(func(): return not _thinker().is_empty(), "a colonist thinks")
	RenderingServer.render_loop_enabled = true
	var person := _thinker()
	if person.is_empty():
		_failures.append("the model answers: %s" % _mind.last_error)
		return ""
	_main.world.focus_on(person["pos"], true)
	return "%s: %s" % [person["name"], _main.sim.minds.spoken(person)]

## The colonist with a thought over their head, or {}.
func _thinker() -> Dictionary:
	for person: Dictionary in _main.sim.colonists:
		if _main.sim.minds.spoken(person) != "":
			return person
	return {}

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
		"characters": _main.sim.colonists.map(func(person: Dictionary) -> String: return _main.sim.minds.character(person)),
		"ai_colonists": _mind.enabled,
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
	get_viewport().get_texture().get_image().save_png(_out.path_join(title + ".png"))

## Written under another name first, so it is never read half done.
func _report(part: String, facts: Dictionary) -> void:
	facts["failures"] = _failures
	var path := _out.path_join(part + ".json")
	var file := FileAccess.open(path + ".part", FileAccess.WRITE)
	file.store_string(JSON.stringify(facts, "\t"))
	file.close()
	DirAccess.rename_absolute(path + ".part", path)
