extends SceneTree
## Checks the link to the language model on this computer: finding the helper
## app and the model, asking questions, downloading, and the settings it keeps.
## A pretend helper app inside this test answers, so no model is needed and
## nothing uses the internet.
##
##   godot --headless --path . --script tests/local_mind_test.gd

const LocalMindScript := preload("res://autoload/local_mind.gd")
const StubWebServer := preload("res://tests/stub_web_server.gd")

const TAGS := "/api/tags"
const CHAT := "/api/chat"
const PULL := "/api/pull"
const MEDIUM := "qwen3.5:2b"
const SMALL := "qwen3.5:0.8b"
const SETTLE_MSEC := 8000
const MOMENT_MSEC := 250
const WATCHDOG_SECONDS := 90.0
const LABELS: Array[String] = ["gather wood", "take a walk"]

var _failures: int = 0
var _finished: Array[String] = []
var _files: Array[String] = []
var _server: StubWebServer
var _answers: Array[Dictionary] = []

func _initialize() -> void:
	# The game's own link loads with the project. Keep it out of the way.
	var live := root.get_node_or_null("LocalMind")
	if live != null:
		live.queue_free()
	create_timer(WATCHDOG_SECONDS).timeout.connect(func() -> void:
		print("LOCAL_MIND_FAILED: still running after %d seconds, finished %s" % [int(WATCHDOG_SECONDS), _finished])
		quit(1))
	_run()

func _run() -> void:
	await process_frame
	var parts: Array[Callable] = [
		_test_starts_switched_off, _test_finds_the_app_and_the_model, _test_a_question_and_its_answer,
		_test_useless_answers, _test_trouble_and_recovery, _test_a_model_that_went_away,
		_test_switching_off_in_the_middle, _test_a_colony_that_went_away, _test_download,
		_test_download_that_fails, _test_stopping_a_download, _test_choosing_a_model,
		_test_settings_on_disk, _test_suggested_model,
	]
	for part in parts:
		_server = StubWebServer.new()
		root.add_child(_server)
		_check(_server.start(), "the pretend app can listen")
		_answers.clear()
		await part.call()
		_server.free()
	_check(_finished.size() == parts.size(), "every part ran to its end, got %s" % [_finished])
	for path in _files:
		DirAccess.remove_absolute(path)
	print("LOCAL_MIND_OK" if _failures == 0 else "LOCAL_MIND_FAILED %d" % _failures)
	quit(0 if _failures == 0 else 1)

# --- Parts ------------------------------------------------------------------

func _test_starts_switched_off() -> void:
	_have_models([MEDIUM])
	var mind := _mind()
	mind.watch(true)
	mind.check()
	mind.start_download()
	mind.ask("You are Ada.", "What now?", LABELS, _hear)
	await _moment()
	_check(_server.requests.is_empty(), "nothing goes out before the player switches it on, got %s" % [_server.requests])
	_check(not mind.enabled and not mind.asked and not mind.is_ready(), "it starts switched off")
	_check(_empty_answers(1), "a question gets an empty answer at once, got %s" % [_answers])
	_check(mind.status_text().contains("own rules"), "the status says so: %s" % mind.status_text())
	_close(mind)
	_finished.append("starts switched off")

func _test_finds_the_app_and_the_model() -> void:
	var mind := _mind()
	mind.look_again_watched = 0.1
	var there: String = mind.address
	mind.address = _closed_address()
	mind.set_enabled(true)
	_check(mind.state == "looking", "it looks for the app right away, got %s" % mind.state)
	await _until(func() -> bool: return mind.state == "no_app")
	_check(mind.state == "no_app" and mind.status_text().contains("not running"), "it says the app is not there: %s" % mind.status_text())
	_have_models([SMALL])
	mind.address = there
	mind.watch(true)
	await _until(func() -> bool: return mind.state == "no_model")
	_check(mind.state == "no_model" and mind.status_text().contains("about 3 GB"), "it says the model is missing: %s" % mind.status_text())
	_check(not mind.is_ready(), "it is not ready without the model")
	_have_models([SMALL, MEDIUM])
	await _until(func() -> bool: return mind.is_ready())
	_check(mind.is_ready(), "it notices the model by itself while the screen is open, got %s" % mind.state)
	var looks := _server.requests.size()
	await _moment()
	_check(_server.requests.size() == looks, "it stops looking once everything is there")
	_close(mind)
	_finished.append("finds the app and the model")

func _test_a_question_and_its_answer() -> void:
	var mind: Node = await _ready_mind()
	_reply({"move": "take a walk", "why": "The snow is lovely."})
	mind.ask("You are Ada.", "It is morning. \"Hi\", said Ünal.", LABELS, _hear)
	_check(mind.is_busy(), "it is busy while it waits")
	mind.ask("You are Bo.", "Me too?", LABELS, _hear)
	_check(_empty_answers(1), "a second question is turned down at once, got %s" % [_answers])
	await _until(func() -> bool: return _answers.size() > 1)
	await _moment()
	_check(_answers.size() == 2 and _answers[1] == {"move": "take a walk", "why": "The snow is lovely."}, "the answer comes back once, got %s" % [_answers])
	_check(not mind.is_busy() and mind.is_ready(), "it is free for the next question")
	_check(mind.answer_seconds >= 0.0 and mind.status_text().contains("last thought took"), "it knows how long that took: %s" % mind.status_text())
	_check(_server.requests.count(CHAT) == 1, "one question went out")
	var sent: Dictionary = JSON.parse_string(_server.bodies[_server.requests.find(CHAT)])
	_check(sent["model"] == MEDIUM and sent["stream"] == false and sent["think"] == false, "it asks the chosen model for one short reply")
	_check(sent["messages"] == [{"role": "system", "content": "You are Ada."}, {"role": "user", "content": "It is morning. \"Hi\", said Ünal."}], "it passes the words on unchanged, got %s" % [sent["messages"]])
	_check(sent["format"]["properties"]["move"]["enum"] == Array(LABELS), "only the offered moves are allowed, got %s" % [sent["format"]])
	_check((sent["format"]["properties"] as Dictionary).keys() == ["move", "why"], "the move comes before the reason")
	_check(int(sent["options"]["num_thread"]) >= 2 and int(sent["options"]["num_thread"]) <= maxi(2, OS.get_processor_count() >> 1), "it leaves half of the processor alone, got %s" % [sent["options"]])
	_close(mind)
	_finished.append("a question and its answer")

func _test_useless_answers() -> void:
	var useless: Array[Variant] = [
		"no JSON at all", "{\"move\": \"take a walk\", \"why\": \"The sno", "[1, 2]", "{\"move\": \"take a walk\"}",
		{"move": "fly to the moon", "why": "Why not."}, {"move": 3, "why": "Three."}, {"move": "take a walk", "why": null},
	]
	for content: Variant in useless:
		var mind: Node = await _ready_mind()
		_answers.clear()
		_reply(content)
		mind.ask("", "", LABELS, _hear)
		await _until(func() -> bool: return not _answers.is_empty())
		_check(_empty_answers(1) and mind.is_ready(), "an answer of %s counts as none, got %s" % [content, _answers])
		_close(mind)
	for body: String in ["", "null", "{}", "{\"message\": \"hi\"}", "{\"message\": {\"content\": 4}}"]:
		var mind: Node = await _ready_mind()
		_answers.clear()
		_server.answer(CHAT, 200, body)
		mind.ask("", "", LABELS, _hear)
		await _until(func() -> bool: return not _answers.is_empty())
		_check(_empty_answers(1), "a reply of '%s' counts as none, got %s" % [body, _answers])
		_close(mind)
	_finished.append("useless answers")

func _test_trouble_and_recovery() -> void:
	var mind: Node = await _ready_mind()
	mind.look_again = 0.4
	_server.answer(CHAT, 500, "{\"error\": \"model requires more system memory (3.4 GiB) than is available (1.1 GiB)\"}")
	for i in range(3):
		_check(mind.is_ready(), "%d failures are not trouble yet" % i)
		mind.ask("", "", LABELS, _hear)
		await _until(func() -> bool: return _answers.size() > i)
	_check(mind.state == "trouble" and not mind.is_ready(), "three failures in a row are trouble, got %s" % mind.state)
	_check(mind.status_text().contains("more system memory"), "the app's own words are passed on: %s" % mind.status_text())
	_check(_empty_answers(3), "every question got its empty answer, got %s" % [_answers])
	await _until(func() -> bool: return mind.is_ready())
	_check(mind.is_ready(), "it tries again after a while")
	mind.ask("", "", LABELS, _hear)
	await _until(func() -> bool: return _answers.size() > 3)
	_check(mind.state == "trouble", "one more failure is enough to pause again, got %s" % mind.state)
	_reply({"move": "gather wood", "why": "It is cold."})
	await _until(func() -> bool: return mind.is_ready())
	mind.ask("", "", LABELS, _hear)
	await _until(func() -> bool: return _answers.size() > 4)
	_check(_answers[-1].get("move") == "gather wood" and mind.last_error == "", "a good answer clears the trouble, got %s" % mind.last_error)
	_close(mind)
	_finished.append("trouble and recovery")

func _test_a_model_that_went_away() -> void:
	var mind: Node = await _ready_mind()
	_server.answer(CHAT, 404, "{\"error\": \"model '%s' not found\"}" % MEDIUM)
	mind.ask("", "", LABELS, _hear)
	await _until(func() -> bool: return not _answers.is_empty())
	_check(mind.state == "no_model" and _empty_answers(1), "a missing model is noticed, got %s" % mind.state)
	_close(mind)
	mind = await _ready_mind()
	_answers.clear()
	mind.address = _closed_address()
	mind.ask("", "", LABELS, _hear)
	await _until(func() -> bool: return not _answers.is_empty())
	_check(_empty_answers(1) and mind.last_error.contains("stopped answering"), "an app that was closed is noticed, got %s" % mind.last_error)
	_close(mind)
	_finished.append("a model that went away")

func _test_switching_off_in_the_middle() -> void:
	var mind: Node = await _ready_mind()
	_server.stay_silent(CHAT)
	mind.ask("", "", LABELS, _hear)
	await _until(func() -> bool: return CHAT in _server.requests)
	mind.set_enabled(false)
	_check(_empty_answers(1) and not mind.is_busy(), "the open question gets its empty answer, got %s" % [_answers])
	_check(mind.state == "off", "it is off at once, got %s" % mind.state)
	await _until(func() -> bool: return _server.visitor_count() == 0)
	_check(_server.visitor_count() == 0, "it hangs up, so the model stops working")
	var before := _server.requests.size()
	await _moment()
	_check(_server.requests.size() == before and _answers.size() == 1, "nothing more goes out or comes back")
	_close(mind)
	_finished.append("switching off in the middle")

func _test_a_colony_that_went_away() -> void:
	var mind: Node = await _ready_mind()
	_reply({"move": "gather wood", "why": "It is cold."})
	var listener := Node.new()
	mind.ask("", "", LABELS, listener.set_meta.bind("heard"))
	listener.free()
	await _until(func() -> bool: return not mind.is_busy())
	_check(not mind.is_busy() and mind.is_ready(), "an answer nobody waits for is let go")
	_close(mind)
	_finished.append("a colony that went away")

func _test_download() -> void:
	_have_models([])
	var mind: Node = await _switched_on("no_model")
	var lines := "{\"status\":\"pulling manifest\"}\n{\"status\":\"pulling aa\",\"digest\":\"aa\",\"total\":3000000000}\n{\"status\":\"pulling aa\",\"digest\":\"aa\",\"total\":3000000000,\"completed\":1500000000}\n"
	# Lines arrive in pieces that end anywhere, not only at line ends.
	_server.drip(PULL, [lines.substr(0, 50), lines.substr(50, 60), lines.substr(110)], 30, true)
	mind.start_download()
	mind.start_download()
	_check(mind.state == "downloading" and mind.progress() < 0.0, "it starts without knowing how much there is")
	await _until(func() -> bool: return mind.progress() > 0.0)
	_check(is_equal_approx(mind.progress(), 0.5) and mind.status_text().contains("1.5 of 3.0 GB"), "it says how far it is: %s" % mind.status_text())
	_check(_server.requests.count(PULL) == 1, "only one download starts")
	_check(JSON.parse_string(_server.bodies[_server.requests.find(PULL)]) == {"model": MEDIUM}, "it asks for the chosen model")
	mind.cancel_download()
	_server.drip(PULL, [
		"{\"status\":\"pulling aa\",\"digest\":\"aa\",\"total\":2000,\"completed\":2000}\n{\"status\":\"pulling bb\",\"digest\":\"bb\",\"total\":2000,\"completed\":500}\n",
		"not json\n\n{\"status\":\"verifying sha256 digest\"}\n{\"status\":\"success\"}\n",
	], 60)
	mind.start_download()
	await _until(func() -> bool: return mind.progress() > 0.0)
	_check(is_equal_approx(mind.progress(), 0.625), "every part of the model counts, got %s" % mind.progress())
	_have_models([MEDIUM])
	await _until(func() -> bool: return mind.is_ready())
	_check(mind.is_ready(), "a finished download is put to use at once, got %s" % mind.state)
	_check(mind.progress() < 0.0 and not mind.is_processing(), "and it stops watching the download")
	_close(mind)
	_finished.append("download")

func _test_download_that_fails() -> void:
	_have_models([])
	var mind: Node = await _switched_on("no_model")
	_server.drip(PULL, ["{\"status\":\"pulling manifest\"}\n", "{\"error\":\"write: no space left on device\"}\n"])
	mind.start_download()
	await _until(func() -> bool: return mind.state == "no_model")
	_check(mind.state == "no_model" and mind.status_text().contains("no space left on device"), "it passes the reason on: %s" % mind.status_text())
	_server.drip(PULL, ["{\"status\":\"pulling manifest\"}\n"])
	mind.start_download()
	_check(mind.last_error == "", "a new try starts with a clean slate")
	await _until(func() -> bool: return mind.state == "no_model")
	_check(mind.last_error.contains("The download stopped"), "a reply that just ends is a failure, got '%s'" % mind.last_error)
	_server.answer(PULL, 400, "{\"error\":\"invalid model name\"}")
	mind.start_download()
	await _until(func() -> bool: return mind.state == "no_model")
	_check(mind.last_error.contains("invalid model name"), "a refusal is a failure, got '%s'" % mind.last_error)
	mind.address = _closed_address()
	mind.start_download()
	await _until(func() -> bool: return mind.state != "downloading")
	_check(mind.state == "no_model" and mind.last_error.contains("The download stopped"), "so is an app that was closed, got %s" % mind.state)
	_close(mind)
	_finished.append("download that fails")

func _test_stopping_a_download() -> void:
	_have_models([])
	var mind: Node = await _switched_on("no_model")
	_server.drip(PULL, ["{\"status\":\"pulling aa\",\"digest\":\"aa\",\"total\":100,\"completed\":10}\n"], 20, true)
	mind.start_download()
	await _until(func() -> bool: return mind.progress() > 0.0)
	mind.cancel_download()
	_check(mind.state == "no_model" and mind.last_error == "", "stopping is not an error, got %s" % mind.last_error)
	await _until(func() -> bool: return _server.visitor_count() == 0)
	_check(_server.visitor_count() == 0, "the app hears that it can stop")
	mind.start_download()
	await _until(func() -> bool: return mind.progress() > 0.0)
	mind.set_enabled(false)
	await _until(func() -> bool: return _server.visitor_count() == 0)
	_check(mind.state == "off" and _server.visitor_count() == 0, "switching off stops a download too, got %s" % mind.state)
	_close(mind)
	_finished.append("stopping a download")

func _test_choosing_a_model() -> void:
	_have_models([MEDIUM])
	var mind: Node = await _switched_on("ready")
	mind.set_model("some-other:7b")
	_check(mind.model == MEDIUM and mind.is_ready(), "a model that is not on offer is ignored")
	mind.set_model(SMALL)
	await _until(func() -> bool: return mind.state == "no_model")
	_check(mind.state == "no_model" and mind.status_text().contains("small model"), "the new choice is looked up: %s" % mind.status_text())
	_have_models([MEDIUM, SMALL])
	_reply({"move": "gather wood", "why": "It is cold."})
	mind.check()
	await _until(func() -> bool: return mind.is_ready())
	mind.ask("", "", LABELS, _hear)
	await _until(func() -> bool: return not _answers.is_empty())
	_check(JSON.parse_string(_server.bodies[_server.requests.find(CHAT)])["model"] == SMALL, "and it is the one that gets asked")
	mind.set_enabled(false)
	var before := _server.requests.size()
	mind.set_model(MEDIUM)
	await _moment()
	_check(mind.model == MEDIUM and mind.state == "off" and _server.requests.size() == before, "choosing while switched off stays quiet")
	_close(mind)
	_finished.append("choosing a model")

func _test_settings_on_disk() -> void:
	_have_models([SMALL])
	var path := _settings_file()
	var mind := _mind(path)
	mind.mark_asked()
	_close(mind)
	mind = _mind(path)
	_check(mind.asked and not mind.enabled, "it remembers that the offer was answered")
	mind.set_model(SMALL)
	mind.set_enabled(true)
	_close(mind)
	mind = _mind(path)
	_check(mind.asked and mind.enabled and mind.model == SMALL, "it remembers the choices")
	await _until(func() -> bool: return mind.is_ready())
	_check(mind.is_ready(), "and gets going by itself, got %s" % mind.state)
	_close(mind)
	for text: String in ["", "{", "[]", "{\"version\": 99, \"enabled\": true}", "{\"version\": 1, \"enabled\": \"yes\", \"asked\": 1, \"model\": 5}", "{\"version\": 1, \"model\": \"gone:1b\"}"]:
		var file := FileAccess.open(path, FileAccess.WRITE)
		file.store_string(text)
		file.close()
		mind = _mind(path)
		_check(not mind.enabled and not mind.asked and not LocalMindScript.model_info(mind.model).is_empty(), "a settings file of '%s' gives a fresh start" % text)
		_close(mind)
	_finished.append("settings on disk")

func _test_suggested_model() -> void:
	_check(LocalMindScript.suggested_model(16_000_000_000, 8) == MEDIUM, "an ordinary computer gets the medium model")
	_check(LocalMindScript.suggested_model(-1, 8) == MEDIUM, "so does one that does not say how much memory it has")
	_check(LocalMindScript.suggested_model(4_000_000_000, 8) == SMALL, "little memory means the small model")
	_check(LocalMindScript.suggested_model(16_000_000_000, 2) == SMALL, "and so does a weak processor")
	_finished.append("suggested model")

# --- Helpers ----------------------------------------------------------------

func _check(passed: bool, what: String) -> void:
	if not passed:
		_failures += 1
		printerr("LOCAL_MIND: not true that ", what)

func _hear(answer: Dictionary) -> void:
	_answers.append(answer)

## Whether exactly `count` answers came, all of them empty.
func _empty_answers(count: int) -> bool:
	return _answers.size() == count and _answers.all(func(answer: Dictionary) -> bool: return answer.is_empty())

func _settings_file() -> String:
	var path := "user://local_mind_test_%d.json" % _files.size()
	_files.append(path)
	DirAccess.remove_absolute(path)
	return path

## A link that talks to the pretend app, with the medium model chosen.
func _mind(path: String = "") -> Node:
	var mind: Node = LocalMindScript.new()
	mind.settings_path = path if path != "" else _settings_file()
	mind.address = _server.address()
	root.add_child(mind)
	if path == "":
		mind.model = MEDIUM
	return mind

func _switched_on(state: String) -> Node:
	var mind := _mind()
	mind.set_enabled(true)
	await _until(func() -> bool: return mind.state == state)
	_check(mind.state == state, "a link starts out as %s, got %s" % [state, mind.state])
	return mind

func _ready_mind() -> Node:
	_have_models([MEDIUM])
	return await _switched_on("ready")

func _close(mind: Node) -> void:
	mind.free()

func _have_models(names: Array) -> void:
	var models := names.map(func(id: String) -> Dictionary: return {"name": id, "model": id, "size": 1})
	_server.answer(TAGS, 200, JSON.stringify({"models": models}))

## Lets the pretend model answer with `content`, written as JSON unless it is text already.
func _reply(content: Variant) -> void:
	var text: String = content if content is String else JSON.stringify(content)
	_server.answer(CHAT, 200, JSON.stringify({"model": MEDIUM, "message": {"role": "assistant", "content": text}, "done": true}))

func _closed_address() -> String:
	var probe := TCPServer.new()
	probe.listen(0, "127.0.0.1")
	var place := "http://127.0.0.1:%d" % probe.get_local_port()
	probe.stop()
	return place

func _until(is_true: Callable) -> void:
	var give_up := Time.get_ticks_msec() + SETTLE_MSEC
	while not is_true.call() and Time.get_ticks_msec() < give_up:
		await process_frame

func _moment() -> void:
	var until := Time.get_ticks_msec() + MOMENT_MSEC
	while Time.get_ticks_msec() < until:
		await process_frame
