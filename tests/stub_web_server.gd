extends Node
## A pretend web service for tests. It listens on this computer only, gives
## each request a canned reply and remembers what it was asked, so a test can
## point the game's lookups here instead of at the real thing.
##
##   var server: Node = preload("res://tests/stub_web_server.gd").new()
##   root.add_child(server)
##   server.start()
##   server.answer("/v1/forecast", 200, "{\"current\": {}}")
##   # ... run the game against server.address() + "/v1/forecast" ...
##   server.requests  # ["/v1/forecast?latitude=30.27&longitude=-97.74"]

const REASONS := {
	200: "OK", 400: "Bad Request", 404: "Not Found", 429: "Too Many Requests",
	500: "Internal Server Error",
}
## A visitor that never finishes asking, or never hangs up, is dropped after this long.
const PATIENCE_MSEC := 15000

## The port being listened on, or 0 while stopped.
var port: int = 0
## Every request since start(), oldest first, as its path and query:
## "/ip/?fields=city".
var requests: Array[String] = []
## What came along with each of those requests. "" for a plain page request.
var bodies: Array[String] = []

var _server := TCPServer.new()
var _answers: Dictionary = {}
var _visitors: Array[Dictionary] = []

## Starts listening on a free port. False when none could be opened.
func start() -> bool:
	if _server.listen(0, "127.0.0.1") != OK:
		return false
	port = _server.get_local_port()
	return true

func stop() -> void:
	for visitor in _visitors:
		(visitor["peer"] as StreamPeerTCP).disconnect_from_host()
	_visitors.clear()
	_server.stop()
	port = 0

## Where this service lives: "http://127.0.0.1:12345".
func address() -> String:
	return "http://127.0.0.1:%d" % port

## Sets the reply for every request whose path starts with `path_start`. When
## several replies fit a request, the longest `path_start` wins. Anything
## without a reply gets a 404. `claimed_length` lets a test announce a bigger
## body than it sends.
func answer(path_start: String, code: int, body: String, claimed_length: int = -1) -> void:
	_answers[path_start] = {"code": code, "body": body, "claimed_length": claimed_length, "silent": false}

## Takes requests whose path starts with `path_start` and never replies.
func stay_silent(path_start: String) -> void:
	_answers[path_start] = {"code": 0, "body": "", "claimed_length": -1, "silent": true}

## Replies bit by bit, as a service does that reports on long work: one of
## `pieces` every `gap_msec`. The reply ends after the last piece, unless
## `hold_open` keeps the visitor waiting for more.
func drip(path_start: String, pieces: Array[String], gap_msec: int = 20, hold_open: bool = false) -> void:
	_answers[path_start] = {"code": 200, "pieces": pieces, "gap_msec": gap_msec, "hold_open": hold_open, "silent": false}

## How many visitors are still connected.
func visitor_count() -> int:
	return _visitors.size()

## Forgets every canned reply, so everything is a 404 again.
func clear_answers() -> void:
	_answers.clear()

func _exit_tree() -> void:
	stop()

func _process(_delta: float) -> void:
	while _server.is_connection_available():
		_visitors.append({
			"peer": _server.take_connection(), "asked": PackedByteArray(), "answered": false,
			"since": Time.get_ticks_msec(), "pieces": [], "next_piece_at": 0,
		})
	for i in range(_visitors.size() - 1, -1, -1):
		var visitor := _visitors[i]
		var peer: StreamPeerTCP = visitor["peer"]
		peer.poll()
		var waited := Time.get_ticks_msec() - int(visitor["since"])
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED or waited > PATIENCE_MSEC:
			peer.disconnect_from_host()
			_visitors.remove_at(i)
			continue
		if bool(visitor["answered"]):
			# Answered: now it is the visitor's turn to hang up.
			_send_next_piece(visitor)
			continue
		var waiting := peer.get_available_bytes()
		if waiting > 0:
			var got: Array = peer.get_partial_data(waiting)
			if int(got[0]) == OK:
				var asked: PackedByteArray = visitor["asked"]
				asked.append_array(got[1])
				visitor["asked"] = asked
		if _is_whole(visitor["asked"]):
			_reply(visitor)

## A request ends at its first blank line, plus as many bytes as it announced.
func _is_whole(asked: PackedByteArray) -> bool:
	var head := asked.get_string_from_utf8().get_slice("\r\n\r\n", 0)
	if head.length() == asked.get_string_from_utf8().length():
		return false
	var announced := 0
	for line in head.split("\r\n"):
		if line.to_lower().begins_with("content-length:"):
			announced = int(line.get_slice(":", 1))
	return asked.size() >= head.to_utf8_buffer().size() + 4 + announced

func _reply(visitor: Dictionary) -> void:
	# "GET /v1/forecast?latitude=1 HTTP/1.1": the middle part is what was asked for.
	var asked := (visitor["asked"] as PackedByteArray).get_string_from_utf8()
	var target := asked.get_slice("\r\n", 0).get_slice(" ", 1)
	requests.append(target)
	bodies.append(asked.substr(asked.find("\r\n\r\n") + 4))
	visitor["answered"] = true
	var reply := {"code": 404, "body": "{}", "claimed_length": -1, "silent": false}
	var best := -1
	for path_start: String in _answers:
		if target.begins_with(path_start) and path_start.length() > best:
			best = path_start.length()
			reply = _answers[path_start]
	if bool(reply["silent"]):
		return
	if reply.has("pieces"):
		(visitor["peer"] as StreamPeerTCP).put_data("HTTP/1.1 200 OK\r\nContent-Type: application/x-ndjson\r\nTransfer-Encoding: chunked\r\n\r\n".to_utf8_buffer())
		visitor["pieces"] = (reply["pieces"] as Array).duplicate()
		visitor["gap_msec"] = int(reply["gap_msec"])
		visitor["hold_open"] = bool(reply["hold_open"])
		return
	var code := int(reply["code"])
	var body := str(reply["body"]).to_utf8_buffer()
	var length := int(reply["claimed_length"]) if int(reply["claimed_length"]) >= 0 else body.size()
	var head := "HTTP/1.1 %d %s\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % [
		code, str(REASONS.get(code, "OK")), length]
	var message := head.to_utf8_buffer()
	message.append_array(body)
	(visitor["peer"] as StreamPeerTCP).put_data(message)

func _send_next_piece(visitor: Dictionary) -> void:
	var pieces: Array = visitor["pieces"]
	if pieces.is_empty() or Time.get_ticks_msec() < int(visitor["next_piece_at"]):
		return
	visitor["next_piece_at"] = Time.get_ticks_msec() + int(visitor["gap_msec"])
	var piece := str(pieces.pop_front()).to_utf8_buffer()
	var message := ("%x\r\n" % piece.size()).to_utf8_buffer()
	message.append_array(piece)
	message.append_array("\r\n".to_utf8_buffer())
	if pieces.is_empty() and not bool(visitor["hold_open"]):
		message.append_array("0\r\n\r\n".to_utf8_buffer())
	(visitor["peer"] as StreamPeerTCP).put_data(message)
