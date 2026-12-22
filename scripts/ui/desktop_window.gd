class_name HFDesktop
extends RefCounted

## What the game needs when it has a window of its own instead of a browser tab:
## full screen that is remembered, a first window that suits the screen, and a
## way out. A browser brings all three itself, so nothing here acts in one.

const SETTINGS_PATH := "user://hearthfall_window.cfg"
## The interface is laid out for this many dots, and a sharp screen needs more.
const BASE_SIZE := Vector2i(1280, 720)
const SCREEN_SHARE := 0.8

static var in_browser: bool = OS.has_feature("web")
static var _mode_before: Window.Mode = Window.MODE_WINDOWED

## Call once, when the game opens.
static func open(window: Window) -> void:
	if in_browser:
		return
	_fit_to_screen(window)
	var settings := ConfigFile.new()
	if settings.load(SETTINGS_PATH) != OK:
		return
	var full = settings.get_value("window", "full_screen", false)
	if full is bool and full:
		set_full_screen(window, true)

## Call when the game closes, so the next start looks the same.
static func close(window: Window) -> void:
	if in_browser or window.mode == Window.MODE_MINIMIZED:
		return
	var settings := ConfigFile.new()
	settings.set_value("window", "full_screen", is_full_screen(window))
	settings.save(SETTINGS_PATH)

static func is_full_screen(window: Window) -> bool:
	return window.mode == Window.MODE_FULLSCREEN or window.mode == Window.MODE_EXCLUSIVE_FULLSCREEN

static func set_full_screen(window: Window, on: bool) -> void:
	if on == is_full_screen(window):
		return
	if on:
		_mode_before = window.mode
		window.mode = Window.MODE_FULLSCREEN
	else:
		window.mode = _mode_before

static func is_full_screen_key(event: InputEventKey) -> bool:
	if in_browser:
		return false
	if event.keycode == KEY_F11:
		return true
	if event.keycode == KEY_ENTER or event.keycode == KEY_KP_ENTER:
		return event.alt_pressed
	# F11 shows the desktop on a Mac, so its own shortcut works too.
	return OS.has_feature("macos") and event.keycode == KEY_F and event.ctrl_pressed and event.meta_pressed

static func full_screen_key_name() -> String:
	return "Ctrl + Cmd + F" if OS.has_feature("macos") else "F11"

## 1280x720 is a small window with tiny words on a sharp screen, and one that
## runs off the edge of a small screen.
static func _fit_to_screen(window: Window) -> void:
	if window.mode != Window.MODE_WINDOWED or window.size != BASE_SIZE:
		return
	var room := DisplayServer.screen_get_usable_rect(window.current_screen).size
	if room.x <= 0 or room.y <= 0:
		return
	var outside := window.get_size_with_decorations()
	if outside.x > room.x or outside.y > room.y:
		window.mode = Window.MODE_MAXIMIZED
		return
	var steps := quarter_steps(room)
	if steps > 1.0:
		window.size = Vector2i(Vector2(BASE_SIZE) * steps)
		window.move_to_center()

## How many times the base size fits in most of the screen, in quarters.
static func quarter_steps(room: Vector2i) -> float:
	var share := Vector2(room) * SCREEN_SHARE / Vector2(BASE_SIZE)
	return maxf(1.0, floorf(minf(share.x, share.y) * 4.0) / 4.0)
