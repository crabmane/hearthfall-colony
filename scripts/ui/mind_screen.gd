class_name HFMindScreen
extends RefCounted
## Where the player switches AI colonists on, picks the size of the model and
## downloads it, plus the card that offers all this once.

const WIDTH := 680.0
const MODES := [
	[true, "MINDS OF THEIR OWN", "Each colonist has habits, a dream and a memory, picks their own next move and says why. Jobs you order still come first, and so do hunger, cold and danger."],
	[false, "COLONY RULES", "Everyone follows the colony's own rules, as the game always worked. Nothing to install."],
]
const OFFER_FROM_DAY := 2

## The whole screen, hidden until open() is called.
var root: Control
var offer: PanelContainer
var mode_buttons: Dictionary = {}
var model_buttons: Dictionary = {}
var state_label: Label
var status_label: Label
var download_bar: ProgressBar
var action_button: Button
var action_note: Label

var _styled: Dictionary = {}

func _init(shell: Dictionary, on_close: Callable) -> void:
	root = shell["root"]
	var body: VBoxContainer = shell["body"]
	var header := HBoxContainer.new()
	body.add_child(header)
	var title := HFUI.eyebrow("AI colonists", HFUI.AMBER)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	var close := HFUI.button("CLOSE", 64, 11)
	close.custom_minimum_size = Vector2(64, 25)
	close.pressed.connect(on_close)
	header.add_child(close)
	body.add_child(_wrapped("A small AI model can think for your colonists. It is free, it runs on this computer, and what they think about is not sent over the internet.", 11, HFUI.MUTED, WIDTH))
	for entry in MODES:
		mode_buttons[entry[0]] = _choice(body, str(entry[1]), str(entry[2]), 40.0, LocalMind.set_enabled.bind(entry[0]))
	body.add_child(HFUI.spacer(2))
	body.add_child(HFUI.eyebrow("Size of the model", HFUI.MUTED))
	var suggested := LocalMind.suggested_model(int(OS.get_memory_info().get("physical", -1)), OS.get_processor_count())
	for info in LocalMind.MODELS:
		var about := "%s %s" % [str(info["size"]).left(1).to_upper() + str(info["size"]).substr(1) + " to download.", str(info["about"])]
		if str(info["id"]) == suggested:
			about += " Suggested for this computer."
		model_buttons[str(info["id"])] = _choice(body, str(info["name"]).to_upper(), about, 34.0, LocalMind.set_model.bind(str(info["id"])))
	var status_panel := HFUI.panel(Color("#18251d"), Color("#405441"), 9.0, 1)
	body.add_child(status_panel)
	var status_box := VBoxContainer.new()
	status_box.add_theme_constant_override("separation", 5)
	status_panel.add_child(status_box)
	state_label = HFUI.medium_label("", 12, HFUI.PARCHMENT)
	status_box.add_child(state_label)
	status_label = _wrapped("", 11, HFUI.MUTED, WIDTH - 20.0)
	status_box.add_child(status_label)
	download_bar = HFUI.bar(0.0, 1.0, HFUI.AMBER, WIDTH - 20.0, 8.0)
	status_box.add_child(download_bar)
	var action_row := HBoxContainer.new()
	action_row.add_theme_constant_override("separation", 12)
	status_box.add_child(action_row)
	action_button = HFUI.primary_button("", 280)
	action_button.custom_minimum_size.y = 34
	action_button.pressed.connect(_act)
	action_row.add_child(action_button)
	action_note = HFUI.label("", 10, HFUI.SUBTLE)
	action_note.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	action_row.add_child(action_note)
	body.add_child(_wrapped("Bigger models give better reasons but take longer. While colonists think, this computer works harder and a laptop's battery drains faster. A small model can say odd things, but it can only choose moves the game allows.", 10, HFUI.SUBTLE, WIDTH))
	# However the screen is closed, the link stops looking every few seconds.
	root.visibility_changed.connect(func() -> void: LocalMind.watch(root.is_visible_in_tree()))

func open() -> void:
	refresh()
	root.visible = true
	root.move_to_front()

func refresh() -> void:
	for value in mode_buttons:
		_style_choice(mode_buttons[value], value == LocalMind.enabled)
		mode_buttons[value].disabled = not LocalMind.available
	var downloading: bool = LocalMind.state == LocalMind.STATE_DOWNLOADING
	for id in model_buttons:
		_style_choice(model_buttons[id], id == LocalMind.model)
		model_buttons[id].disabled = not LocalMind.available or (downloading and id != LocalMind.model)
	var fraction: float = LocalMind.progress()
	download_bar.visible = downloading
	download_bar.value = maxf(0.0, fraction)
	if not LocalMind.available:
		state_label.text = "Only in the desktop game"
		status_label.text = "A web page cannot reach a model on your computer. Here, colonists follow the colony's own rules."
	else:
		state_label.text = _state_title()
		status_label.text = LocalMind.status_text()
	var label := _action() if LocalMind.available else ""
	action_button.get_parent().visible = label != ""
	action_button.text = label
	action_note.text = LocalMind.APP_URL.trim_prefix("https://") if LocalMind.state == LocalMind.STATE_NO_APP else ""

func _state_title() -> String:
	match LocalMind.state:
		LocalMind.STATE_LOOKING:
			return "Looking"
		LocalMind.STATE_NO_APP:
			return "Step 1 of 2: get %s running" % LocalMind.APP_NAME
		LocalMind.STATE_NO_MODEL:
			return "Step 2 of 2: download the model"
		LocalMind.STATE_DOWNLOADING:
			var fraction: float = LocalMind.progress()
			return "Downloading" if fraction < 0.0 else "Downloading: %d%%" % int(fraction * 100.0)
		LocalMind.STATE_READY:
			return "On"
		LocalMind.STATE_TROUBLE:
			return "Something went wrong"
	return "Off"

## What the button in the status panel does now, or "" for no button.
func _action() -> String:
	match LocalMind.state:
		LocalMind.STATE_NO_APP:
			return "GET %s, FREE" % LocalMind.APP_NAME.to_upper()
		LocalMind.STATE_NO_MODEL:
			return "DOWNLOAD, %s" % str(LocalMind.model_info(LocalMind.model)["size"]).to_upper()
		LocalMind.STATE_DOWNLOADING:
			return "STOP THE DOWNLOAD"
		LocalMind.STATE_TROUBLE:
			return "TRY AGAIN"
	return ""

func _act() -> void:
	match LocalMind.state:
		LocalMind.STATE_NO_APP:
			OS.shell_open(LocalMind.APP_URL)
		LocalMind.STATE_NO_MODEL:
			LocalMind.start_download()
		LocalMind.STATE_DOWNLOADING:
			LocalMind.cancel_download()
		LocalMind.STATE_TROUBLE:
			LocalMind.check()
	refresh()

# --- The one-time offer -----------------------------------------------------

## Builds the card in the top right corner. It does not stop the game.
func build_offer(parent: Control, on_set_up: Callable) -> void:
	offer = HFUI.panel(Color("#17231c"), HFUI.AMBER, 10.0, 2)
	offer.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	offer.offset_left = -354
	offer.offset_right = -14
	offer.offset_top = 78
	offer.offset_bottom = 78
	offer.visible = false
	offer.mouse_filter = Control.MOUSE_FILTER_STOP
	parent.add_child(offer)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	offer.add_child(box)
	box.add_child(HFUI.eyebrow("AI colonists", HFUI.AMBER))
	box.add_child(_wrapped("Want your colonists to have minds of their own? A small AI model on this computer can pick each one's next move and say why. It is free, and setting it up takes one app and one download.", 11, HFUI.PARCHMENT, 316.0))
	var yes := HFUI.primary_button("SHOW ME", 316)
	yes.custom_minimum_size.y = 34
	yes.pressed.connect(func() -> void:
		LocalMind.mark_asked()
		on_set_up.call()
	)
	box.add_child(yes)
	var later := HFUI.button("NOT NOW", 316, 11)
	later.custom_minimum_size.y = 30
	later.pressed.connect(LocalMind.mark_asked)
	box.add_child(later)
	box.add_child(_wrapped("You can find this any time under MENU, AI COLONISTS.", 10, HFUI.SUBTLE, 316.0))

## Waits for the second day, when the player has seen how colonists live without it.
func offer_wanted(sim: ColonySim) -> bool:
	return sim != null and sim.mind_source == LocalMind and LocalMind.available and not LocalMind.asked and sim.absolute_day >= OFFER_FROM_DAY

# --- Pieces -----------------------------------------------------------------

func _choice(parent: VBoxContainer, title: String, about: String, height: float, on_pressed: Callable) -> Button:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	parent.add_child(row)
	var pick := HFUI.button(title, 220, 12)
	pick.custom_minimum_size = Vector2(220, height)
	pick.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	pick.pressed.connect(on_pressed)
	row.add_child(pick)
	var text := _wrapped(about, 11, HFUI.PARCHMENT, 448.0)
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(text)
	return pick

## Restyles a button only when its choice changes: this runs several times a second.
func _style_choice(button: Button, chosen: bool) -> void:
	if _styled.get(button) == chosen:
		return
	_styled[button] = chosen
	if chosen:
		button.add_theme_stylebox_override("normal", HFUI.style_box(Color("#4b3a22"), HFUI.AMBER_LIGHT, 10.0, 2, 1))
		button.add_theme_color_override("font_color", HFUI.AMBER_LIGHT)
	else:
		button.add_theme_stylebox_override("normal", HFUI.style_box(HFUI.PANEL_LIGHT, HFUI.BORDER, 10.0, 2, 2))
		button.add_theme_color_override("font_color", HFUI.PARCHMENT)

func _wrapped(text: String, font_size: int, color: Color, width: float) -> Label:
	var label := HFUI.label(text, font_size, color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(width, 0)
	return label
