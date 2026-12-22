extends Node
## The colonists' link to a language model on this computer.
##
## The model runs in Ollama, a free helper app that the player installs once.
## The game talks to it at this computer's own address, so nothing a colonist
## thinks leaves the machine and nothing has to be paid for. It is switched off
## until the player turns it on, and until then nothing here uses the network.
##
## ColonyMinds asks its questions through is_ready(), is_busy() and ask().
## Nothing else in the simulation knows about the model.

signal changed

const SETTINGS_VERSION := 1
const APP_NAME := "Ollama"
const APP_URL := "https://ollama.com/download"

const STATE_OFF := "off"
const STATE_LOOKING := "looking"
const STATE_NO_APP := "no_app"
const STATE_NO_MODEL := "no_model"
const STATE_DOWNLOADING := "downloading"
const STATE_READY := "ready"
const STATE_TROUBLE := "trouble"

## The models on offer, smallest first. `id` is the name Ollama knows it by.
const MODELS: Array[Dictionary] = [
	{"id": "qwen3.5:0.8b", "name": "Small", "size": "about 1.3 GB", "about": "For older or smaller computers. Quick, with simpler reasons."},
	{"id": "qwen3.5:2b", "name": "Medium", "size": "about 3 GB", "about": "A good fit for most computers."},
	{"id": "qwen3.5:4b", "name": "Large", "size": "about 4 GB", "about": "Thinks best. Wants a strong computer or a graphics card."},
]
const SMALL_MODEL := "qwen3.5:0.8b"
const DEFAULT_MODEL := "qwen3.5:2b"
## Below this much memory, or this many processor cores, the small model is suggested.
const MEDIUM_NEEDS_BYTES := 7_000_000_000
const MEDIUM_NEEDS_CORES := 4

const LOOK_TIMEOUT := 8.0
## The first answer has to wait until the model is loaded from disk.
const ANSWER_TIMEOUT := 120.0
const MAX_BODY_BYTES := 1048576
## How often to look again for the app or the model: often while the player has
## the setup screen open, seldom otherwise.
const LOOK_AGAIN_WATCHED := 4.0
const LOOK_AGAIN := 60.0
const FAILURES_ARE_TROUBLE := 3
## Checking a finished download takes a while without a word from the app.
const DOWNLOAD_PATIENCE_MSEC := 180000

## Low, or a small model's reasons wander off from the move it picked.
const TEMPERATURE := 0.4
const CONTEXT_TOKENS := 2048
const ANSWER_TOKENS := 120
const REASON_LENGTH := 160
## How long the app keeps the model in memory after the last question.
const KEEP_LOADED := "5m"
const JSON_HEADERS: Array[String] = ["Content-Type: application/json", "Accept: application/json"]

var settings_path := "user://local_mind.json"
var address := "http://127.0.0.1:11434"
var look_again_watched := LOOK_AGAIN_WATCHED
var look_again := LOOK_AGAIN

var enabled: bool = false
## A web page may not talk to other programs on the computer it runs on.
var available: bool = not OS.has_feature("web")
## Whether the player has answered the one-time offer.
var asked: bool = false
var model: String = DEFAULT_MODEL
var state: String = STATE_OFF
var last_error: String = ""
## How long the last answer took, or -1 before the first one.
var answer_seconds: float = -1.0

var _look_up: HTTPRequest
var _talk: HTTPRequest
var _timer: Timer
var _looking: bool = false
var _watched: bool = false
var _failures: int = 0

var _waiting: bool = false
var _on_answer: Callable = Callable()
var _labels: Array[String] = []
var _asked_at: int = 0

var _download: HTTPClient
var _download_asked: bool = false
var _download_heard_at: int = 0
var _unread := PackedByteArray()
## Bytes done and in total for each part of the model, by the part's digest.
var _parts: Dictionary = {}

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)
	_look_up = HTTPRequest.new()
	_look_up.timeout = LOOK_TIMEOUT
	_look_up.body_size_limit = MAX_BODY_BYTES
	add_child(_look_up)
	_look_up.request_completed.connect(_on_look_up_completed)
	_talk = HTTPRequest.new()
	_talk.timeout = ANSWER_TIMEOUT
	_talk.body_size_limit = MAX_BODY_BYTES
	add_child(_talk)
	_talk.request_completed.connect(_on_talk_completed)
	_timer = Timer.new()
	_timer.one_shot = true
	add_child(_timer)
	_timer.timeout.connect(check)
	load_settings()
	if enabled:
		check.call_deferred()

# --- What the colonists use -------------------------------------------------

func is_ready() -> bool:
	return state == STATE_READY

## True while a question waits for its answer. The model takes one at a time.
func is_busy() -> bool:
	return _waiting

## Asks the model to pick one of `labels` and say why. `on_answer` is called
## exactly once: with {"move": label, "why": sentence}, or with {} when there
## is no usable answer.
func ask(system: String, prompt: String, labels: Array[String], on_answer: Callable) -> void:
	if not is_ready() or is_busy() or labels.is_empty():
		on_answer.call({})
		return
	_waiting = true
	_on_answer = on_answer
	_labels = labels.duplicate()
	_asked_at = Time.get_ticks_msec()
	# The order of the keys matters: the model fills them in from the top, so it
	# names its move first and then explains that move.
	var question := JSON.stringify({
		"model": model,
		"stream": false,
		"think": false,
		"keep_alive": KEEP_LOADED,
		"messages": [{"role": "system", "content": system}, {"role": "user", "content": prompt}],
		"format": {
			"type": "object",
			"properties": {
				"move": {"type": "string", "enum": _labels},
				"why": {"type": "string", "maxLength": REASON_LENGTH},
			},
			"required": ["move", "why"],
		},
		"options": {
			"temperature": TEMPERATURE,
			"num_ctx": CONTEXT_TOKENS,
			"num_predict": ANSWER_TOKENS,
			"num_thread": _threads(),
		},
	}, "", false)
	if _talk.request(address + "/api/chat", PackedStringArray(JSON_HEADERS), HTTPClient.METHOD_POST, question) != OK:
		_answer_failed("The question could not be sent.")

# --- What the setup screen uses ---------------------------------------------

func set_enabled(value: bool) -> void:
	asked = true
	if value != enabled:
		enabled = value
		_stop()
	save_settings()
	if enabled:
		check()
	changed.emit()

## Records that the player answered the one-time offer without switching anything.
func mark_asked() -> void:
	if asked:
		return
	asked = true
	save_settings()
	changed.emit()

func set_model(id: String) -> void:
	if id == model or model_info(id).is_empty():
		return
	model = id
	_stop()
	save_settings()
	check()
	changed.emit()

## Tells the link that the player is looking at the setup screen, so it notices
## a newly installed app or model within seconds.
func watch(watching: bool) -> void:
	_watched = watching
	if watching:
		check()

## The entry of MODELS with this id, or {}.
static func model_info(id: String) -> Dictionary:
	for info in MODELS:
		if str(info["id"]) == id:
			return info
	return {}

## The model to start with on a computer with this much memory and this many cores.
static func suggested_model(memory_bytes: int, cores: int) -> String:
	if (memory_bytes > 0 and memory_bytes < MEDIUM_NEEDS_BYTES) or cores < MEDIUM_NEEDS_CORES:
		return SMALL_MODEL
	return DEFAULT_MODEL

## One or two plain sentences on how things stand.
func status_text() -> String:
	var info := model_info(model)
	match state:
		STATE_OFF:
			return "Colonists follow the colony's own rules. No model is running."
		STATE_LOOKING:
			return "Looking for %s on this computer…" % APP_NAME
		STATE_NO_APP:
			return "%s is not running on this computer. If you have it, open it. If not, get it with the button below and install it. The game then finds it by itself." % APP_NAME
		STATE_NO_MODEL:
			var text := "%s is running. The %s model still has to be downloaded, %s." % [APP_NAME, str(info["name"]).to_lower(), info["size"]]
			return text if last_error == "" else "%s %s" % [last_error, text]
		STATE_DOWNLOADING:
			var total := _download_bytes("total")
			if total <= 0.0:
				return "Starting the download…"
			return "Downloading the %s model: %.1f of %.1f GB. You can keep playing." % [str(info["name"]).to_lower(), _download_bytes("done") / 1e9, total / 1e9]
		STATE_TROUBLE:
			return "%s Colonists follow the colony's own rules for now. Trying again shortly." % last_error
	if last_error != "":
		return "%s Trying again." % last_error
	if answer_seconds < 0.0:
		return "Ready. Colonists start thinking for themselves as they work. The first thought takes the longest."
	return "Colonists are thinking for themselves. The last thought took %.0f seconds." % maxf(1.0, answer_seconds)

## How much of the download is done, from 0 to 1. -1 when that is not known.
func progress() -> float:
	var total := _download_bytes("total")
	return clampf(_download_bytes("done") / total, 0.0, 1.0) if state == STATE_DOWNLOADING and total > 0.0 else -1.0

# --- Settings on disk -------------------------------------------------------

func load_settings() -> void:
	enabled = false
	asked = false
	model = suggested_model(int(OS.get_memory_info().get("physical", -1)), OS.get_processor_count())
	if not FileAccess.file_exists(settings_path):
		return
	var file := FileAccess.open(settings_path, FileAccess.READ)
	if file == null:
		return
	var data: Variant = _parse(file.get_as_text())
	file.close()
	if not data is Dictionary or not _is_number(data.get("version")) or int(data["version"]) != SETTINGS_VERSION:
		return
	enabled = data.get("enabled") is bool and bool(data["enabled"]) and available
	asked = data.get("asked") is bool and bool(data["asked"])
	if data.get("model") is String and not model_info(str(data["model"])).is_empty():
		model = str(data["model"])

func save_settings() -> void:
	var file := FileAccess.open(settings_path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify({
		"version": SETTINGS_VERSION,
		"enabled": enabled,
		"asked": asked,
		"model": model,
	}, "\t"))
	file.close()

# --- Finding the app and the model ------------------------------------------

## Looks whether the app runs and has the model. Does nothing while switched off.
func check() -> void:
	if not enabled or _looking or state == STATE_DOWNLOADING or not is_inside_tree():
		return
	_timer.stop()
	_looking = true
	if state == STATE_OFF:
		_set_state(STATE_LOOKING)
	if _look_up.request(address + "/api/tags") != OK:
		_on_look_up_completed(HTTPRequest.RESULT_CANT_CONNECT, 0, PackedStringArray(), PackedByteArray())

func _on_look_up_completed(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	_looking = false
	var data: Variant = _parse(body.get_string_from_utf8())
	if result != HTTPRequest.RESULT_SUCCESS:
		_set_state(STATE_NO_APP)
	elif code != 200 or not data is Dictionary or not data.get("models") is Array:
		last_error = "%s gave an answer the game does not understand." % APP_NAME
		_set_state(STATE_TROUBLE)
	elif _has_model(data["models"]):
		_set_state(STATE_READY)
	else:
		_set_state(STATE_NO_MODEL)
	_look_again_later()

func _has_model(found: Array) -> bool:
	return found.any(func(entry: Variant) -> bool: return entry is Dictionary and str(entry.get("name", "")) == model)

func _look_again_later() -> void:
	match state:
		STATE_NO_APP, STATE_NO_MODEL:
			_timer.start(look_again_watched if _watched else look_again)
		STATE_TROUBLE:
			_timer.start(look_again)

func _set_state(value: String) -> void:
	if value == state:
		return
	state = value
	if state != STATE_READY:
		_drop_question()
	changed.emit()

## Drops whatever is going on, for a new setting to start from scratch.
func _stop() -> void:
	_timer.stop()
	_look_up.cancel_request()
	_looking = false
	_close_download()
	_failures = 0
	last_error = ""
	answer_seconds = -1.0
	_set_state(STATE_OFF)

# --- Answers ----------------------------------------------------------------

func _on_talk_completed(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var data: Variant = _parse(body.get_string_from_utf8()) if result == HTTPRequest.RESULT_SUCCESS else null
	if code == 200 and data is Dictionary:
		var answer := _read_answer(data)
		if answer.is_empty():
			_answer_failed("The model's answer made no sense.")
			return
		_failures = 0
		last_error = ""
		answer_seconds = (Time.get_ticks_msec() - _asked_at) / 1000.0
		_give(answer)
	elif code == 404:
		# The model was removed since the last look.
		_set_state(STATE_NO_MODEL)
		_look_again_later()
	elif result == HTTPRequest.RESULT_TIMEOUT:
		_answer_failed("The model took too long to answer. A smaller one may suit this computer better.")
	elif result != HTTPRequest.RESULT_SUCCESS:
		_answer_failed("%s stopped answering." % APP_NAME)
	else:
		_answer_failed(_quote_app(data, "%s could not run the model." % APP_NAME))

## The move and the reason in the app's reply, or {} when they are of no use.
func _read_answer(reply: Dictionary) -> Dictionary:
	var message: Variant = reply.get("message")
	if not message is Dictionary or not message.get("content") is String:
		return {}
	var picked: Variant = _parse(str(message["content"]))
	if not picked is Dictionary or not picked.get("move") is String or not picked.get("why") is String:
		return {}
	if not str(picked["move"]) in _labels:
		return {}
	return {"move": str(picked["move"]), "why": str(picked["why"])}

func _answer_failed(problem: String) -> void:
	_failures += 1
	last_error = problem
	if _failures >= FAILURES_ARE_TROUBLE:
		# After the pause, a single failure is enough to pause again.
		_failures = FAILURES_ARE_TROUBLE - 1
		_set_state(STATE_TROUBLE)
		_look_again_later()
	else:
		_give({})

func _drop_question() -> void:
	if _waiting:
		_talk.cancel_request()
		_give({})

func _give(answer: Dictionary) -> void:
	var on_answer := _on_answer
	_waiting = false
	_on_answer = Callable()
	# The colony that asked may be gone by now.
	if on_answer.is_valid():
		on_answer.call(answer)

## Leaves half of the computer to the game and everything else.
func _threads() -> int:
	return maxi(2, OS.get_processor_count() >> 1)

# --- Downloading the model --------------------------------------------------

func start_download() -> void:
	if state != STATE_NO_MODEL:
		return
	_timer.stop()
	_look_up.cancel_request()
	_looking = false
	last_error = ""
	_download = HTTPClient.new()
	_download_asked = false
	_download_heard_at = Time.get_ticks_msec()
	_unread.clear()
	_parts.clear()
	_set_state(STATE_DOWNLOADING)
	set_process(true)
	var place := address.get_slice("://", 1)
	if _download.connect_to_host(place.get_slice(":", 0), int(place.get_slice(":", 1))) != OK:
		_download_stopped({})

## Stops the download. The app keeps what it has and goes on from there next time.
func cancel_download() -> void:
	if state != STATE_DOWNLOADING:
		return
	_close_download()
	_set_state(STATE_NO_MODEL)
	_look_again_later()

func _process(_delta: float) -> void:
	_download.poll()
	match _download.get_status():
		HTTPClient.STATUS_RESOLVING, HTTPClient.STATUS_CONNECTING, HTTPClient.STATUS_REQUESTING:
			pass
		HTTPClient.STATUS_CONNECTED when not _download_asked:
			_download_asked = true
			_download.request(HTTPClient.METHOD_POST, "/api/pull", PackedStringArray(JSON_HEADERS), JSON.stringify({"model": model}))
		HTTPClient.STATUS_BODY:
			while _download != null and _download.get_status() == HTTPClient.STATUS_BODY:
				var bytes := _download.read_response_body_chunk()
				if bytes.is_empty():
					break
				_download_heard_at = Time.get_ticks_msec()
				_unread.append_array(bytes)
				_read_download_lines()
		_:
			# The reply is over without a word of success. A short error comes
			# without a line end, so what is left may still say what happened.
			_download_stopped(_parse(_unread.get_string_from_utf8()))
	if _download != null and Time.get_ticks_msec() - _download_heard_at > DOWNLOAD_PATIENCE_MSEC:
		_download_stopped({})

## The app reports on the download one line at a time, each a small JSON object.
func _read_download_lines() -> void:
	while _download != null:
		var end := _unread.find(10)
		if end < 0:
			return
		var line: Variant = _parse(_unread.slice(0, end).get_string_from_utf8())
		_unread = _unread.slice(end + 1)
		if not line is Dictionary:
			continue
		if line.has("error"):
			_download_stopped(line)
		elif str(line.get("status", "")) == "success":
			_close_download()
			_set_state(STATE_LOOKING)
			check()
		elif line.get("digest") is String and _is_number(line.get("total")):
			var done: Variant = line.get("completed")
			_parts[line["digest"]] = {"done": float(done) if _is_number(done) else 0.0, "total": float(line["total"])}

func _download_stopped(line: Variant) -> void:
	_close_download()
	last_error = _quote_app(line, "The download stopped. Check your internet connection and free disk space, then try again.")
	_set_state(STATE_NO_MODEL)
	_look_again_later()

func _close_download() -> void:
	set_process(false)
	if _download != null:
		_download.close()
	_download = null

func _download_bytes(key: String) -> float:
	var sum := 0.0
	for part: Dictionary in _parts.values():
		sum += float(part[key])
	return sum

# --- Small helpers ----------------------------------------------------------

## `text`, with the app's own words on the matter when it gave any.
static func _quote_app(reply: Variant, text: String) -> String:
	if not reply is Dictionary or not reply.get("error") is String:
		return text
	return "%s %s says: \"%s\"." % [text, APP_NAME, str(reply["error"]).strip_edges().trim_suffix(".").left(160)]

static func _parse(text: String) -> Variant:
	var json := JSON.new()
	return json.data if text != "" and json.parse(text) == OK else null

static func _is_number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(float(value))
