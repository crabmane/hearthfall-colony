extends SceneTree
## Checks what the game needs in a window of its own: closing it keeps the
## colony, there is a way out, full screen works and is remembered, and none of
## it shows up in a browser. Everything is saved in a folder made for this run,
## so the colonies of whoever runs it are left alone.
##
##   godot --headless --path . --script tests/desktop_test.gd
##
## Full screen needs a real window. Leave out --headless to check that too.

const SCREEN := Rect2(0, 0, 1280, 720)
const WATCHDOG_SECONDS := 120.0
const SETTLE_MSEC := 4000
## File times are in whole seconds.
const NEXT_SECOND := 1.1

var _failures: int = 0
var _folder: String = ""
## The game's main script, but quitting is only counted.
var _staying_open: GDScript


func _initialize() -> void:
	ProjectSettings.set_setting("application/config/use_custom_user_dir", true)
	ProjectSettings.set_setting("application/config/custom_user_dir_name", "hearthfall_desktop_test_%d" % OS.get_process_id())
	_folder = OS.get_user_data_dir()
	DirAccess.make_dir_recursive_absolute(_folder)
	# A wait that never ends must fail the run, not hang it.
	create_timer(WATCHDOG_SECONDS).timeout.connect(_give_up)
	call_deferred("_run")


func _check(ok: bool, what: String) -> void:
	if not ok:
		_failures += 1
		print("DESKTOP_FAIL ", what)


## Like _check for two values that should match. Says what came instead.
func _same(got: Variant, wanted: Variant, what: String) -> void:
	if typeof(got) != typeof(wanted) or got != wanted:
		_failures += 1
		print("DESKTOP_FAIL ", what, ": got ", got, ", wanted ", wanted)


func _give_up() -> void:
	print("DESKTOP_FAILED the run did not finish in %d seconds" % int(WATCHDOG_SECONDS))
	_clear_folder()
	quit(1)


func _run() -> void:
	_staying_open = GDScript.new()
	_staying_open.source_code = "extends \"res://scripts/main.gd\"\nvar quits: int = 0\nfunc _quit() -> void:\n\tquits += 1\n"
	_check(_staying_open.reload() == OK, "the game's main script can be extended")
	var has_window := DisplayServer.get_name() != "headless"
	if not has_window:
		root.size = SCREEN.size

	var parts: Array[Callable] = [
		_check_newest_save_first, _check_title_finds_every_save, _check_closing_keeps_the_colony,
		_check_closing_with_nothing_to_save, _check_failed_save_asks_first, _check_save_and_quit_button,
		_check_broken_saves, _check_buttons_fit, _check_browser_version, _check_keys_and_sizes,
	]
	if has_window:
		parts.append(_check_full_screen)
	for part: Callable in parts:
		_empty_folder()
		# A part that crashes gives nothing back, and its later checks never run.
		var finished: Variant = await part.call()
		_check(finished == true, "%s runs to its end" % part.get_method())

	_clear_folder()
	if _failures == 0:
		print("DESKTOP_OK" if has_window else "DESKTOP_OK (full screen not checked: there is no window)")
	else:
		print("DESKTOP_FAILED ", _failures)
	quit(1 if _failures > 0 else 0)


# -----------------------------------------------------------------------------
# Saves
# -----------------------------------------------------------------------------

func _check_newest_save_first() -> bool:
	_same(ColonySim.saves(), [] as Array[String], "no saves are found in an empty folder")
	_write(ColonySim.EXIT_SAVE_PATH, "one")
	await create_timer(NEXT_SECOND).timeout
	_write(ColonySim.SAVE_PATH, "two")
	await create_timer(NEXT_SECOND).timeout
	_write(ColonySim.AUTOSAVE_PATH, "three")
	_same(ColonySim.saves(), [ColonySim.AUTOSAVE_PATH, ColonySim.SAVE_PATH, ColonySim.EXIT_SAVE_PATH] as Array[String], "the newest save comes first")
	await create_timer(NEXT_SECOND).timeout
	_write(ColonySim.EXIT_SAVE_PATH, "four")
	_same(ColonySim.saves(), [ColonySim.EXIT_SAVE_PATH, ColonySim.AUTOSAVE_PATH, ColonySim.SAVE_PATH] as Array[String], "a save that is written again moves to the front")
	return true


func _check_title_finds_every_save() -> bool:
	var main = await _open_game()
	_check(main.hud.title_continue.disabled, "with no save there is nothing to continue")
	await _close_game(main)
	for path: String in [ColonySim.SAVE_PATH, ColonySim.AUTOSAVE_PATH, ColonySim.EXIT_SAVE_PATH]:
		_empty_folder()
		_write(path, "{}")
		main = await _open_game()
		_check(not main.hud.title_continue.disabled, "the title screen offers %s after a restart" % path.get_file())
		await _close_game(main)
	return true


func _check_closing_keeps_the_colony() -> bool:
	var main = await _open_game()
	_check(not auto_accept_quit, "the game gets to save before its window closes")
	await _start_colony(main)
	_write(ColonySim.SAVE_PATH, "saved by hand")
	_write(ColonySim.AUTOSAVE_PATH, "saved at dawn")
	main.sim.resources["wood"] = 4321
	_ask_to_close()
	_same(main.quits, 1, "closing the window closes the game")
	_same(_read(ColonySim.SAVE_PATH), "saved by hand", "closing leaves the save made by hand alone")
	_same(_read(ColonySim.AUTOSAVE_PATH), "saved at dawn", "closing leaves the dawn save alone")
	await _close_game(main)

	main = await _open_game()
	main.hud.title_continue.pressed.emit()
	await _frames(3)
	_check(main.game_active, "the colony can be continued after a restart")
	_same(main.sim.resources["wood"] if main.sim != null else -1, 4321, "it is the colony as it was when the window closed")
	await _close_game(main)
	return true


func _check_closing_with_nothing_to_save() -> bool:
	var main = await _open_game()
	_ask_to_close()
	_same(main.quits, 1, "closing on the title screen closes the game")
	_button(main.hud.title_screen, "QUIT").pressed.emit()
	_same(main.quits, 2, "QUIT on the title screen closes the game")
	await _start_colony(main)
	main._on_colony_fallen()
	_ask_to_close()
	_same(main.quits, 3, "closing after the colony has fallen closes the game")
	_same(ColonySim.saves(), [] as Array[String], "none of those leave a save behind")
	await _close_game(main)
	return true


func _check_failed_save_asks_first() -> bool:
	var main = await _open_game()
	await _start_colony(main)
	# A folder in the way of the file makes the save fail on every system.
	DirAccess.make_dir_absolute(_folder.path_join(ColonySim.EXIT_SAVE_PATH.get_file()))
	_ask_to_close()
	_same(main.quits, 0, "a colony that cannot be saved keeps the game open")
	_check(main.hud.confirm_overlay.visible and main.hud.confirm_text.text.contains("could not be saved"), "the player is told that saving failed")
	main.hud.handle_escape()
	_check(not main.hud.confirm_overlay.visible and main.game_active and main.quits == 0, "the player can go back to the colony")
	_ask_to_close()
	main.hud.confirm_yes.pressed.emit()
	_same(main.quits, 1, "the player can quit anyway")
	await _close_game(main)
	return true


func _check_save_and_quit_button() -> bool:
	var main = await _open_game()
	await _start_colony(main)
	main.hud._open_pause()
	_button(main.hud.pause_overlay, "SAVE AND QUIT").pressed.emit()
	_same(main.quits, 1, "SAVE AND QUIT closes the game")
	_same(ColonySim.saves(), [ColonySim.SAVE_PATH] as Array[String], "it saves where SAVE COLONY does")
	_empty_folder()
	DirAccess.make_dir_absolute(_folder.path_join(ColonySim.SAVE_PATH.get_file()))
	_button(main.hud.pause_overlay, "SAVE AND QUIT").pressed.emit()
	_check(main.quits == 1 and main.hud.confirm_overlay.visible, "it asks first when the colony cannot be saved")
	await _close_game(main)
	return true


func _check_broken_saves() -> bool:
	var main = await _open_game()
	await _start_colony(main)
	main.sim.resources["wood"] = 1234
	main.sim.save_game(ColonySim.AUTOSAVE_PATH)
	var whole := _read(ColonySim.AUTOSAVE_PATH)
	await _close_game(main)
	await create_timer(NEXT_SECOND).timeout
	_write(ColonySim.EXIT_SAVE_PATH, whole.left(whole.length() / 2))

	main = await _open_game()
	main.hud.title_continue.pressed.emit()
	await _frames(3)
	_same(main.sim.resources["wood"] if main.sim != null else -1, 1234, "a save that was cut short does not hide the one before it")
	await _close_game(main)

	_write(ColonySim.AUTOSAVE_PATH, whole.left(whole.length() / 2))
	main = await _open_game()
	main.hud.title_continue.pressed.emit()
	await _frames(3)
	_check(not main.game_active and main.hud.title_screen.visible and main.hud.title_continue.disabled, "with only broken saves the title screen stops offering them")
	await _close_game(main)
	return true


# -----------------------------------------------------------------------------
# Screens
# -----------------------------------------------------------------------------

func _check_buttons_fit() -> bool:
	var main = await _open_game()
	var hud = main.hud
	var help := _button(hud.title_screen, "HOW TO PLAY")
	var leave := _button(hud.title_screen, "QUIT")
	_check(leave != null and leave.global_position.y == help.global_position.y and leave.global_position.x >= help.get_global_rect().end.x, "QUIT sits beside HOW TO PLAY on the title screen")
	_same(roundi(leave.get_global_rect().end.x), roundi(hud.title_continue.get_global_rect().end.x), "the two are as wide as the button above them")
	await _start_colony(main)
	hud._open_pause()
	await _frames(3)
	for words: String in ["FULL SCREEN", "SAVE AND QUIT"]:
		_check(_button(hud.pause_overlay, words) != null, "the pause menu has %s" % words)
	_check_inside(hud.pause_overlay, "the pause menu")
	hud._open_help(false)
	await _frames(3)
	_check(_says(hud.help_overlay, "F11: full screen"), "the help names the full screen key")
	_check_inside(hud.help_overlay, "the help")
	hud._open_cloud(false)
	await _frames(3)
	_check(_says(hud.cloud_overlay, "browser version") and _button(hud.cloud_overlay, "RETRY CONNECTION") == null, "cloud saves say where they are instead of failing to connect")
	_check_inside(hud.cloud_overlay, "the cloud screen")
	await _close_game(main)
	return true


func _check_browser_version() -> bool:
	auto_accept_quit = true
	HFDesktop.in_browser = true
	var main = await _open_game()
	var hud = main.hud
	_check(auto_accept_quit, "a browser closes its tab without the game's help")
	_check(_button(hud.title_screen, "QUIT") == null, "a browser has no QUIT on the title screen")
	_same(roundi(_button(hud.title_screen, "HOW TO PLAY").size.x), roundi(hud.title_continue.size.x), "HOW TO PLAY keeps its row to itself there")
	await _start_colony(main)
	hud._open_pause()
	for words: String in ["FULL SCREEN", "SAVE AND QUIT"]:
		_check(_button(hud.pause_overlay, words) == null, "a browser has no %s in the pause menu" % words)
	_check(not _says(hud.help_overlay, "full screen"), "the help does not name the full screen key there")
	hud._open_cloud(false)
	await _frames(2)
	_check(not _says(hud.cloud_overlay, "in the browser version"), "cloud saves work as before there")
	_ask_to_close()
	_check(main.quits == 0 and ColonySim.saves().is_empty(), "closing the tab saves nothing")
	await _close_game(main)
	HFDesktop.in_browser = false
	return true


func _check_keys_and_sizes() -> bool:
	_check(HFDesktop.is_full_screen_key(_key(KEY_F11)), "F11 is the full screen key")
	_check(HFDesktop.is_full_screen_key(_key(KEY_ENTER, true)), "Alt and Enter works too")
	_check(not HFDesktop.is_full_screen_key(_key(KEY_ENTER)) and not HFDesktop.is_full_screen_key(_key(KEY_F)), "Enter and F alone do not")
	HFDesktop.in_browser = true
	_check(not HFDesktop.is_full_screen_key(_key(KEY_F11)), "a browser keeps F11 for itself")
	HFDesktop.in_browser = false
	for row: Array in [
		[Vector2i(1366, 728), 1.0, "a small laptop"], [Vector2i(1920, 1040), 1.0, "a full HD screen"],
		[Vector2i(2560, 1400), 1.5, "a 1440p screen"], [Vector2i(3840, 2088), 2.25, "a 4K screen"],
		[Vector2i(2940, 1800), 1.75, "a sharp laptop screen"], [Vector2i(3440, 1400), 1.5, "a wide screen"],
	]:
		_same(HFDesktop.quarter_steps(row[0]), row[1], "the first window suits %s" % row[2])
	return true


## Needs a real window.
func _check_full_screen() -> bool:
	var main = await _open_game()
	_check(not HFDesktop.is_full_screen(root), "the first start is in a window")
	Input.parse_input_event(_key(KEY_F11))
	await _until(func() -> bool: return HFDesktop.is_full_screen(root))
	_check(HFDesktop.is_full_screen(root), "F11 fills the screen from the title screen")
	var whole_screen := DisplayServer.screen_get_size(root.current_screen)
	await _until(func() -> bool: return root.size == whole_screen)
	_same(root.size, whole_screen, "the picture is as large as the screen")
	await _start_colony(main)
	main.hud._open_pause()
	var button: Button = main.hud.pause_full_screen
	_same(button.text, "LEAVE FULL SCREEN", "the pause menu knows it is full screen")
	HFDesktop.close(root)
	button.pressed.emit()
	await _until(func() -> bool: return not HFDesktop.is_full_screen(root) and button.text == "FULL SCREEN")
	_check(not HFDesktop.is_full_screen(root), "the pause menu leaves full screen")
	_same(button.text, "FULL SCREEN", "its button changes with the window")
	await _close_game(main)

	main = await _open_game()
	await _until(func() -> bool: return HFDesktop.is_full_screen(root))
	_check(HFDesktop.is_full_screen(root), "the game opens in full screen when it was closed that way")
	HFDesktop.set_full_screen(root, false)
	await _until(func() -> bool: return not HFDesktop.is_full_screen(root))
	HFDesktop.close(root)
	await _close_game(main)

	main = await _open_game()
	await _frames(20)
	_check(not HFDesktop.is_full_screen(root), "and in a window when it was closed that way")
	await _close_game(main)
	return true


# -----------------------------------------------------------------------------
# Helpers
# -----------------------------------------------------------------------------

## Loaded here and left untyped: naming the game's screens in this script would
## load them before the autoloads they need.
func _open_game() -> Control:
	var main = load("res://scenes/main.tscn").instantiate()
	main.set_script(_staying_open)
	root.add_child(main)
	await _frames(3)
	return main


func _close_game(main: Control) -> void:
	main.queue_free()
	await _frames(2)


func _start_colony(main: Control) -> void:
	main._start_new_colony()
	main.sim.set_speed(0)
	main.sim.auto_save_enabled = false
	await _frames(3)


## What the window does when the player closes it.
func _ask_to_close() -> void:
	root.propagate_notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)


func _key(code: Key, alt: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.alt_pressed = alt
	event.pressed = true
	return event


func _button(part: Node, label: String) -> Button:
	for button: Button in part.find_children("*", "Button", true, false):
		if button.text == label:
			return button
	return null


func _says(part: Node, words: String) -> bool:
	for label: Label in part.find_children("*", "Label", true, false):
		if label.text.contains(words):
			return true
	return false


## Every button and line of text lies on the screen and inside its panel.
func _check_inside(overlay: Control, what: String) -> void:
	var panel: Control = overlay.find_children("*", "PanelContainer", true, false)[0]
	var frame := panel.get_global_rect()
	_check(SCREEN.encloses(frame), "%s fits a 1280x720 window (it covers %s)" % [what, frame])
	for item: Control in overlay.find_children("*", "Button", true, false) + overlay.find_children("*", "Label", true, false):
		if item.is_visible_in_tree():
			_check(frame.grow(0.5).encloses(item.get_global_rect()), "%s keeps \"%s\" inside" % [what, item.get("text")])


func _frames(count: int) -> void:
	for i in count:
		await process_frame


func _until(done: Callable) -> void:
	var deadline := Time.get_ticks_msec() + SETTLE_MSEC
	while not done.call() and Time.get_ticks_msec() < deadline:
		await process_frame


func _write(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func _read(path: String) -> String:
	return FileAccess.get_file_as_string(path)


## Removes the saves and window settings this run made, and folders in their place.
func _empty_folder() -> void:
	for path: String in [ColonySim.SAVE_PATH, ColonySim.AUTOSAVE_PATH, ColonySim.EXIT_SAVE_PATH, HFDesktop.SETTINGS_PATH]:
		DirAccess.remove_absolute(_folder.path_join(path.get_file()))


func _clear_folder() -> void:
	_empty_folder()
	# Other parts of the game keep small files of their own there.
	for file: String in DirAccess.get_files_at(_folder):
		DirAccess.remove_absolute(_folder.path_join(file))
	DirAccess.remove_absolute(_folder)
