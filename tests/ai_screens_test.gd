extends SceneTree
## Plays through everything the player sees of AI colonists in the real game: the
## menu buttons, the setup screen, the one-time offer, and what colonists say.
## A pretend helper app inside this test answers, so no model is needed and
## nothing uses the internet.
##
##   godot --headless --path . --script tests/ai_screens_test.gd

const StubWebServer := preload("res://tests/stub_web_server.gd")

const TAGS := "/api/tags"
const CHAT := "/api/chat"
const PULL := "/api/pull"
const SMALL := "qwen3.5:0.8b"
const MEDIUM := "qwen3.5:2b"
const LARGE := "qwen3.5:4b"
const REASON := "I want to see the trees."
const SETTINGS_PATH := "user://ai_screens_test_mind.json"
const SKY_SETTINGS_PATH := "user://ai_screens_test_sky.json"
const SETTLE_MSEC := 8000
const MOMENT_MSEC := 500
const WATCHDOG_SECONDS := 90.0
const DAY := 1440.0

var _failures: int = 0
var _server: StubWebServer = StubWebServer.new()
# Untyped: naming the game's screens or autoloads in this script would load them
# before they are ready.
var _mind
var _sky
var _main
var _hud
var _sim: ColonySim

func _initialize() -> void:
	create_timer(WATCHDOG_SECONDS).timeout.connect(func() -> void:
		print("AI_SCREENS_FAILED: still running after %d seconds" % int(WATCHDOG_SECONDS))
		quit(1))
	_run()

func _run() -> void:
	await process_frame
	root.add_child(_server)
	_check(_server.start(), "the pretend app can listen")
	_start_afresh()
	_main = load("res://scenes/main.tscn").instantiate()
	root.add_child(_main)
	await _frames(2)
	_hud = _main.hud
	for part: Callable in [
		_check_title_screen, _check_offer, _check_setting_up, _check_first_thought, _check_record,
		_check_work_screen, _check_speech_boxes, _check_in_a_browser,
	]:
		# A part that crashes gives nothing back, and its later checks never run.
		var finished: Variant = await part.call()
		_check(finished == true, "%s runs to its end" % part.get_method())
	_main.queue_free()
	_mind.set_enabled(false)
	for path in [SETTINGS_PATH, SKY_SETTINGS_PATH]:
		DirAccess.remove_absolute(path)
	print("AI_SCREENS_OK" if _failures == 0 else "AI_SCREENS_FAILED %d" % _failures)
	quit(0 if _failures == 0 else 1)

# --- Parts ------------------------------------------------------------------

func _check_title_screen() -> bool:
	var minds := _button(_hud.title_screen, "AI COLONISTS")
	var sky := _button(_hud.title_screen, "REAL SKY")
	_check(minds.global_position.y == sky.global_position.y and minds.global_position.x >= sky.get_global_rect().end.x,
		"the title screen's AI colonists button sits beside Real Sky")
	_check(minds.get_global_rect().end.x <= _button(_hud.title_screen, "BEGIN A NEW COLONY").get_global_rect().end.x + 0.5,
		"the three buttons fit the width of the column")
	_press(_hud.title_screen, "AI COLONISTS")
	_check(_screen().visible, "the title screen opens the setup screen")
	_check(_main._modal_open(), "the setup screen keeps keys and clicks away from the game behind it")
	_press(_screen(), "CLOSE")
	_check(not _screen().visible and not _hud.pause_overlay.visible, "closing it from the title screen does not land in the pause menu")

	_main._start_new_colony()
	_sim = _main.sim
	_sim.set_speed(0)
	_sim.auto_save_enabled = false
	_check(_sim.mind_source == _mind, "a new colony thinks with the model on this computer")
	return true

func _check_offer() -> bool:
	var offer: Control = _hud.mind_screen.offer
	_sky.mark_asked()
	await _shown()
	_check(not offer.visible, "the offer waits while the first day lasts")
	_sim.time_min += DAY
	_sim._sync_calendar()
	await _shown()
	_check(offer.visible, "the second day brings the offer")

	_sky.asked = false
	_sky.changed.emit()
	await _shown()
	_check(_hud.sky_offer.visible and not offer.visible, "it lets the Real Sky offer go first")
	_sky.mark_asked()
	_hud.show_colonist(int(_sim.colonists[0]["id"]))
	await _shown()
	_check(not offer.visible, "it does not cover a colonist's record")
	_hud.close_inspector()
	await _shown()
	_check(offer.visible, "it comes back when the record is closed")

	_press(offer, "NOT NOW")
	await _shown()
	_check(_mind.asked and not offer.visible and not _screen().visible, "\"not now\" puts it away")
	var kept: Variant = JSON.parse_string(FileAccess.get_file_as_string(SETTINGS_PATH))
	_check(kept is Dictionary and kept.get("asked") == true, "the answer is remembered for the next session")

	_mind.asked = false
	_mind.changed.emit()
	await _shown()
	_press(offer, "SHOW ME")
	await _shown()
	_check(_mind.asked and _screen().visible and not offer.visible, "\"show me\" opens the setup screen and puts it away")
	_check(not _mind.enabled and _server.requests.is_empty(), "looking around switches nothing on and sends nothing")
	_press(_screen(), "CLOSE")
	return true

func _check_setting_up() -> bool:
	var ui = _hud.mind_screen
	_hud._open_pause()
	var minds := _button(_hud.pause_overlay, "AI COLONISTS")
	_check(minds.global_position.y == _button(_hud.pause_overlay, "REAL SKY").global_position.y, "the pause menu's two buttons share a row")
	_press(_hud.pause_overlay, "AI COLONISTS")
	_check(_screen().visible and not _hud.pause_overlay.visible, "the pause menu opens the setup screen")
	_check(_hud.handle_escape() and not _screen().visible and _hud.pause_overlay.visible, "Escape goes back to the pause menu")
	_press(_hud.pause_overlay, "AI COLONISTS")
	_same(ui.state_label.text, "Off", "it starts switched off")
	_check(not ui.action_button.is_visible_in_tree(), "there is nothing more to press while it is off")

	# Nothing installed yet. The button that opens the download page is only looked at.
	_press(_screen(), "MEDIUM")
	_press(_screen(), "MINDS OF THEIR OWN")
	_check(ui.state_label.text != "Off", "a press shows its effect at once")
	await _until(func() -> bool: return ui.state_label.text.begins_with("Step 1"))
	_same(ui.state_label.text, "Step 1 of 2: get Ollama running", "without the app, the first step is to get it")
	_same(ui.action_button.text, "GET OLLAMA, FREE", "the button offers the app")
	_same(ui.action_note.text, "ollama.com/download", "the player sees where the button leads")

	# The player installs and opens the app. Nobody presses anything here.
	_have_models([])
	_mind.address = _server.address()
	await _until(func() -> bool: return ui.state_label.text.begins_with("Step 2"))
	_same(ui.state_label.text, "Step 2 of 2: download the model", "the screen finds the app by itself")
	_same(ui.action_button.text, "DOWNLOAD, ABOUT 3 GB", "the button says how big the medium model is")
	_same(ui.action_note.text, "", "no web address stands beside the download button")
	_press(_screen(), "LARGE")
	await _until(func() -> bool: return ui.action_button.text == "DOWNLOAD, ABOUT 4 GB")
	_same([_mind.model, ui.action_button.text], [LARGE, "DOWNLOAD, ABOUT 4 GB"], "another size changes what would be downloaded")
	_press(_screen(), "MEDIUM")
	await _until(func() -> bool: return ui.action_button.text == "DOWNLOAD, ABOUT 3 GB")

	# A download that the player stops, then one that ends well.
	_server.drip(PULL, [_pulled(500), _pulled(1000)] as Array[String], 20, true)
	_press(_screen(), "DOWNLOAD, ABOUT 3 GB")
	await _until(func() -> bool: return ui.state_label.text == "Downloading: 50%")
	_same(ui.state_label.text, "Downloading: 50%", "the screen says how far the download is")
	_check(ui.download_bar.visible and is_equal_approx(ui.download_bar.value, 0.5), "the bar is half full")
	_same([ui.model_buttons[SMALL].disabled, ui.model_buttons[MEDIUM].disabled, ui.model_buttons[LARGE].disabled], [true, false, true],
		"the other sizes wait until the download is done")
	_press(_screen(), "STOP THE DOWNLOAD")
	await _until(func() -> bool: return ui.action_button.text == "DOWNLOAD, ABOUT 3 GB")
	_check(ui.state_label.text.begins_with("Step 2") and not ui.download_bar.visible and not ui.model_buttons[SMALL].disabled, "stopping it goes back to the second step")
	_server.drip(PULL, [_pulled(2000), "{\"status\":\"success\"}\n"] as Array[String])
	_have_models([MEDIUM])
	_press(_screen(), "DOWNLOAD, ABOUT 3 GB")
	await _until(func() -> bool: return ui.state_label.text == "On")
	_same(ui.state_label.text, "On", "after the download the model is on")
	_check(not ui.action_button.is_visible_in_tree(), "there is nothing left to press")

	_press(_screen(), "CLOSE")
	_check(not _screen().visible and _hud.pause_overlay.visible, "closing the screen goes back to the pause menu")
	_hud.pause_overlay.visible = false
	var before := _server.requests.size()
	await _moment()
	_same(_server.requests.size(), before, "a closed screen stops looking every moment")
	return true

## From the player's switch all the way to words over a colonist's head.
func _check_first_thought() -> bool:
	var answer := JSON.stringify({"move": "take a walk", "why": REASON})
	_server.answer(CHAT, 200, JSON.stringify({"message": {"role": "assistant", "content": answer}, "done": true}))
	_sim.set_speed(2)
	await _until(func() -> bool: return _speaker() != {})
	_sim.set_speed(0)
	_check(_speaker() != {}, "within moments a colonist acts on a thought of their own and says it")
	return true

func _check_record() -> bool:
	var c := _speaker()
	_hud.show_colonist(int(c["id"]))
	await _shown()
	var refs: Dictionary = _hud.inspector_refs
	_same(refs["mind_thought"].text, "“%s”" % REASON, "the record quotes the last thought")
	_same(refs["mind_character"].text, _sim.minds.character(c), "it says what they are like and dream of")
	_check(not refs["mind_memories"].visible or not _sim.minds.memories(c, 1).is_empty(), "memories show only when there are some")
	var line: Label = refs["mind_thought"]
	_sim.minds.remember(c, "saw a comet")
	await _shown()
	_check(is_instance_valid(line) and _hud.inspector_refs["mind_thought"] == line, "the open record is not built again with every refresh")
	_check(refs["mind_memories"].visible and refs["mind_memories"].text.begins_with("Lately: Saw a comet"), "the newest memory comes first, got %s" % refs["mind_memories"].text)
	_check(not refs["mind_note"].visible, "no warning while the model answers")

	# The app is closed while the colony plays on.
	_mind.address = _closed_address()
	_mind.check()
	await _until(func() -> bool: return refs["mind_note"].visible)
	_check(refs["mind_note"].visible, "the record says so when the model stops answering")

	_mind.set_enabled(false)
	await _shown()
	_check(not _hud.inspector_refs.has("mind_thought"), "switched off, the record has nothing on their mind")
	_mind.address = _server.address()
	_mind.set_enabled(true)
	await _until(func() -> bool: return _hud.inspector_refs.has("mind_thought"))
	_check(_hud.inspector_refs.has("mind_thought"), "switched back on, the open record gets it back")
	_hud.close_inspector()
	return true

func _check_work_screen() -> bool:
	await _until(func() -> bool: return _mind.is_ready())
	_hud._open_work()
	await _shown()
	_check(_says(_hud.work_overlay, "4 is an order"), "with minds of their own, the work screen says which number is an order")
	_hud._close_work()
	_mind.set_enabled(false)
	_hud._open_work()
	await _shown()
	_check(_says(_hud.work_overlay, "Higher priorities are picked first") and not _says(_hud.work_overlay, "4 is an order"), "without them it explains the old rules")
	_hud._close_work()
	_hud._open_help(false)
	_check(_says(_hud.help_overlay, "AI COLONISTS in the menu"), "the help screen says where to find AI colonists")
	_hud.help_overlay.visible = false
	return true

func _check_speech_boxes() -> bool:
	var said: Array[Dictionary] = []
	for x in [0.0, 20.0, -30.0, 500.0, 10.0]:
		said.append({"box": _main.overlay._clear_of(Rect2(x, 100.0, 120.0, 30.0), said)})
	for i in said.size():
		for j in i:
			_check(not (said[i]["box"] as Rect2).intersects(said[j]["box"]), "box %d stays clear of box %d" % [i, j])
	_same((said[0]["box"] as Rect2).position.y, 100.0, "the first box stays where it belongs")
	_same((said[3]["box"] as Rect2).position.y, 100.0, "so does one with nobody near")
	return true

func _check_in_a_browser() -> bool:
	_mind.asked = false
	_mind.available = false
	_mind.changed.emit()
	await _shown()
	_check(not _hud.mind_screen.offer.visible, "a browser game never offers what it cannot do")
	_hud._open_minds(true)
	_same(_hud.mind_screen.state_label.text, "Only in the desktop game", "the setup screen says why")
	_check(_button(_screen(), "MINDS OF THEIR OWN").disabled and _button(_screen(), "LARGE").disabled, "its choices cannot be pressed")
	_check(not _hud.mind_screen.action_button.is_visible_in_tree(), "it offers no download")
	_press(_screen(), "CLOSE")
	_mind.available = true
	return true

# --- Helpers ----------------------------------------------------------------

## Puts the game's link to the model, and its real sky, on settings of this
## test's own, as on a first start. The player's own settings stay as they are.
func _start_afresh() -> void:
	_mind = root.get_node("LocalMind")
	_mind.settings_path = SETTINGS_PATH
	_mind.set_enabled(false)
	DirAccess.remove_absolute(SETTINGS_PATH)
	_mind.load_settings()
	_mind.address = _closed_address()
	_mind.look_again_watched = 0.2
	_sky = root.get_node("RealWorld")
	_sky.settings_path = SKY_SETTINGS_PATH

func _screen() -> Control:
	return _hud.mind_screen.root

## Someone with words over their head right now, or {}.
func _speaker() -> Dictionary:
	for c in _sim.colonists:
		if _sim.minds.spoken(c) == REASON:
			return c
	return {}

func _button(part: Node, label: String) -> Button:
	for button: Button in part.find_children("*", "Button", true, false):
		if button.text == label:
			return button
	return null

func _press(part: Node, label: String) -> void:
	var button := _button(part, label)
	_check(button != null and button.is_visible_in_tree() and not button.disabled, "there is a \"%s\" button to press" % label)
	if button != null:
		button.pressed.emit()

func _says(part: Node, words: String) -> bool:
	for label: Label in part.find_children("*", "Label", true, false):
		if label.text.contains(words):
			return true
	return false

func _have_models(names: Array) -> void:
	_server.answer(TAGS, 200, JSON.stringify({"models": names.map(func(id: String) -> Dictionary: return {"name": id, "model": id})}))

## One line of a download of 2000 bytes.
func _pulled(done: int) -> String:
	return "{\"status\":\"pulling\",\"digest\":\"a\",\"total\":2000,\"completed\":%d}\n" % done

func _closed_address() -> String:
	var probe := TCPServer.new()
	probe.listen(0, "127.0.0.1")
	var place := "http://127.0.0.1:%d" % probe.get_local_port()
	probe.stop()
	return place

func _check(ok: bool, what: String) -> void:
	if not ok:
		_failures += 1
		print("AI_SCREENS_FAIL ", what)

func _same(got: Variant, wanted: Variant, what: String) -> void:
	_check(typeof(got) == typeof(wanted) and got == wanted, "%s: got %s, wanted %s" % [what, got, wanted])

func _shown() -> void:
	await _frames(3)
	_hud._refresh_game()

func _frames(count: int) -> void:
	for i in count:
		await process_frame

func _until(is_true: Callable) -> void:
	var give_up := Time.get_ticks_msec() + SETTLE_MSEC
	while not is_true.call() and Time.get_ticks_msec() < give_up:
		await process_frame

func _moment() -> void:
	var until := Time.get_ticks_msec() + MOMENT_MSEC
	while Time.get_ticks_msec() < until:
		await process_frame
