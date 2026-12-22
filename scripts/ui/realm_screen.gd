class_name HFRealmScreen
extends VBoxContainer

# The World screen: the map, every faction, trade with whoever is visiting, the
# colony's boats, and the chronicle. It reads HFRealm and calls its actions.

signal closed

const TABS := [["map", "MAP"], ["factions", "FACTIONS"], ["trade", "TRADE"], ["boats", "BOATS"], ["chronicle", "CHRONICLE"]]
const WIDTH := 1112.0
const BODY_HEIGHT := 508.0
const STANCE := {
	"hostile": {"text": "HOSTILE", "color": HFUI.RED},
	"neutral": {"text": "NEUTRAL", "color": HFUI.AMBER},
	"ally": {"text": "ALLY", "color": HFUI.GREEN},
}
const NOTE_TYPES := {
	"colony": ["COLONY", HFUI.AMBER_LIGHT], "war": ["WAR", HFUI.RED], "peace": ["PEACE", HFUI.GREEN],
	"founding": ["FOUNDING", HFUI.BLUE], "trouble": ["TROUBLE", HFUI.VIOLET],
}

var sim: ColonySim
var realm: HFRealm
var tab: String = "map"

var _tabs: Dictionary = {}
var _word: Label
var _body: VBoxContainer
var _scroll: ScrollContainer
var _map: HFRealmMapView
var _place_id: int = HFRealmMapView.HOME
var _live: Array[Callable] = []
# The goods from the stores that the open tab has rows for.
var _listed: Array = []
var _built_for: String = ""
var _visit_id: int = -1
var _give: Dictionary = {}
var _take: Dictionary = {}
var _hull: String = ""
var _boat_id: int = -1
var _port_id: int = -1
var _cargo: Dictionary = {}
var _wants: Array = []
var _notes_shown: String = "all"

func _init() -> void:
	add_theme_constant_override("separation", 8)
	custom_minimum_size = Vector2(WIDTH, 0)
	var header := HFUI.hbox(6)
	add_child(header)
	var title := HFUI.eyebrow("The world", HFUI.AMBER)
	title.custom_minimum_size = Vector2(130, 0)
	title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(title)
	for entry in TABS:
		var button := HFUI.button(str(entry[1]), 118, 12)
		button.toggle_mode = true
		button.pressed.connect(show_tab.bind(str(entry[0])))
		header.add_child(button)
		_tabs[str(entry[0])] = button
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(gap)
	var close := HFUI.button("CLOSE", 74, 12)
	close.pressed.connect(func(): closed.emit())
	header.add_child(close)
	_body = HFUI.vbox(8)
	_body.custom_minimum_size = Vector2(WIDTH, BODY_HEIGHT)
	add_child(_body)
	_word = HFUI.medium_label(" ", 13)
	add_child(_word)

func _say(text: String, is_error: bool = false) -> void:
	_word.text = text
	_word.add_theme_color_override("font_color", HFUI.RUST if is_error else HFUI.GREEN)

# Opens on whatever is waiting for an answer, or on the map.
func open(colony_sim: ColonySim) -> void:
	if sim != colony_sim:
		sim = colony_sim
		_place_id = HFRealmMapView.HOME
		_visit_id = -1
		_boat_id = -1
		_port_id = -1
		_clear_table()
		_cargo = {}
		_wants = []
	realm = sim.realm
	if not realm.demands.is_empty():
		show_tab("factions")
	elif realm.waiting_count() > 0:
		show_tab("trade")
	else:
		show_tab("map")

func show_visit(visit_id: int) -> void:
	if visit_id != _visit_id:
		_visit_id = visit_id
		_clear_table()
	show_tab("trade")

func show_tab(name: String) -> void:
	tab = name
	_say(" ")
	_built_for = ""
	_listed = []
	refresh()

# Rebuilds only when the world has changed, so buttons hold still under the mouse.
func refresh() -> void:
	if realm == null:
		return
	if _state() != _built_for:
		_rebuild()
		# Building can settle on a visitor or a boat, so the state is read again.
		_built_for = _state()
	for update in _live:
		update.call()

func _state() -> String:
	# Goods that arrive need a row. One that runs out keeps its row until something
	# else changes, so a good that comes and goes does not rebuild the list each time.
	var goods := ",".join(_held().filter(func(id): return not id in _listed)) if tab in ["trade", "boats"] else ""
	return "%s:%d:%d:%d:%d:%d:%s:%s" % [tab, realm.revision, _visit_id, _boat_id, _port_id, realm.berth_total(), _notes_shown, goods]

func _held() -> Array:
	return HFRealmDefs.VALUES.keys().filter(func(id): return sim.resource_qty(id) > 0)

# The goods to list rows for, most wanted first. What has run out leaves the pile too.
func _list_stores(wanted: Array, pile: Dictionary) -> Array:
	_listed = _held()
	for id in pile.keys():
		if not id in _listed:
			pile.erase(id)
	var order := _listed.duplicate()
	order.sort_custom(func(a, b): return int(a in wanted) > int(b in wanted))
	return order

func _rebuild() -> void:
	var kept := _scroll.scroll_vertical if is_instance_valid(_scroll) and _built_for.begins_with(tab + ":") else 0
	_live.clear()
	_scroll = null
	for child in _body.get_children():
		_body.remove_child(child)
		child.queue_free()
	for key in _tabs:
		_tabs[key].set_pressed_no_signal(key == tab)
		_tabs[key].add_theme_color_override("font_color", HFUI.AMBER_LIGHT if key == tab else HFUI.PARCHMENT)
		_tabs[key].add_theme_color_override("font_pressed_color", HFUI.AMBER_LIGHT)
	_tabs["factions"].text = "FACTIONS" if realm.demands.is_empty() else "FACTIONS (!)"
	var callers := _callers()
	_tabs["trade"].text = "TRADE" if callers.is_empty() else "TRADE (%d)" % callers.size()
	match tab:
		"map":
			_build_map()
		"factions":
			_build_factions()
		"trade":
			_build_trade(callers)
		"boats":
			_build_boats()
		"chronicle":
			_build_chronicle()
	if _scroll != null and kept > 0:
		_restore_scroll.call_deferred(_scroll, kept)

func _restore_scroll(scroll: ScrollContainer, at: int) -> void:
	await get_tree().process_frame
	if is_instance_valid(scroll):
		scroll.scroll_vertical = at

# -----------------------------------------------------------------------------
# Small pieces
# -----------------------------------------------------------------------------

func _text(text: String, width: float, size: int = 12, color: Color = HFUI.MUTED) -> Label:
	var label := HFUI.label(text, size, color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(width, 0)
	return label

func _heading(text: String) -> Label:
	return HFUI.eyebrow(text, HFUI.AMBER)

func _add_scroll(parent: Control, size: Vector2) -> VBoxContainer:
	_scroll = ScrollContainer.new()
	_scroll.custom_minimum_size = size
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	parent.add_child(_scroll)
	var list := HFUI.vbox(8)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(list)
	return list

func _chip(color: Color) -> Control:
	var chip := ColorRect.new()
	chip.color = color
	chip.custom_minimum_size = Vector2(12, 12)
	chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return chip

func _faction_line(f: Dictionary, size: int = 16) -> HBoxContainer:
	var row := HFUI.hbox(8)
	row.add_child(_chip(realm.color_of(f)))
	var name := HFUI.medium_label(str(f["name"]), size)
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name.clip_text = true
	row.add_child(name)
	var mark: Dictionary = STANCE[realm.stance(f)]
	row.add_child(HFUI.medium_label("%s %+d" % [mark["text"], int(round(float(f["standing"])))], 12, mark["color"]))
	return row

func _names(ids: Array) -> String:
	var parts: Array[String] = []
	for id in ids:
		parts.append(HFDefs.resource_name(str(id)).to_lower())
	return ", ".join(parts)

func _days(days: float) -> String:
	if days < 0.75:
		return "under a day"
	var whole := int(round(days))
	return "%d day%s" % [whole, "" if whole == 1 else "s"]

func _answer(error: String, good: String = "") -> void:
	if not error.is_empty():
		_say(error, true)
	else:
		_say(good if not good.is_empty() else " ")
	refresh()

func _wide(text: String, action: Callable, error: String = "", danger: bool = false) -> Button:
	var button := HFUI.danger_button(text) if danger else HFUI.button(text, 0, 12)
	button.add_theme_font_size_override("font_size", 12)
	button.disabled = not error.is_empty()
	button.tooltip_text = error
	button.pressed.connect(action)
	return button

# One good with buttons to put more or less of it on the table.
func _good_row(id: String, table: Dictionary, limit: Callable, note: Callable) -> HBoxContainer:
	var row := HFUI.hbox(4)
	var name := HFUI.label(HFDefs.resource_name(id), 13)
	name.custom_minimum_size = Vector2(104, 0)
	row.add_child(name)
	var have := HFUI.label("", 12, HFUI.MUTED)
	have.custom_minimum_size = Vector2(52, 0)
	row.add_child(have)
	var info := HFUI.label("", 12, HFUI.SUBTLE)
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(info)
	var count := HFUI.medium_label("", 14)
	count.custom_minimum_size = Vector2(34, 0)
	count.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var step := func(amount: int):
		table[id] = clampi(int(table.get(id, 0)) + amount, 0, int(limit.call()))
		if int(table[id]) == 0:
			table.erase(id)
		refresh()
	for entry in [["-5", -5], ["-1", -1], ["", 0], ["+1", 1], ["+5", 5]]:
		if int(entry[1]) == 0:
			row.add_child(count)
			continue
		var button := HFUI.button(str(entry[0]), 38, 12)
		button.custom_minimum_size = Vector2(38, 26)
		for look in ["normal", "hover", "pressed"]:
			var box: StyleBoxFlat = button.get_theme_stylebox(look).duplicate()
			box.set_content_margin_all(3.0)
			button.add_theme_stylebox_override(look, box)
		button.pressed.connect(step.bind(int(entry[1])))
		row.add_child(button)
	_live.append(func():
		var top := int(limit.call())
		if int(table.get(id, 0)) > top:
			table[id] = top
			if top == 0:
				table.erase(id)
		var now := int(table.get(id, 0))
		have.text = "of %d" % top
		info.text = str(note.call())
		count.text = str(now)
		count.add_theme_color_override("font_color", HFUI.AMBER_LIGHT if now > 0 else HFUI.SUBTLE))
	return row

func _box(parent: Control, width: float, height: float = 0.0) -> VBoxContainer:
	var panel := HFUI.panel(Color("#1a271f"), Color("#3e5140"), 10.0, 1)
	panel.custom_minimum_size = Vector2(width, height)
	parent.add_child(panel)
	var list := HFUI.vbox(6)
	panel.add_child(list)
	return list

# -----------------------------------------------------------------------------
# Map
# -----------------------------------------------------------------------------

func _build_map() -> void:
	var row := HFUI.hbox(12)
	_body.add_child(row)
	var left := HFUI.vbox(6)
	row.add_child(left)
	_map = HFRealmMapView.new()
	_map.picked.connect(func(id):
		_place_id = id
		_built_for = ""
		refresh())
	if _place_id != HFRealmMapView.HOME and realm.settlement(_place_id).is_empty():
		_place_id = HFRealmMapView.HOME
	_map.chosen = _place_id
	left.add_child(_map)
	left.add_child(HFUI.label("Big squares are capitals. Red dashes are wars. Diamonds travel by land, sails by water.", 11, HFUI.SUBTLE))
	_live.append(func(): _map.show_realm(realm))
	var width := WIDTH - _map.custom_minimum_size.x - 12.0
	var side := HFUI.vbox(8)
	side.custom_minimum_size = Vector2(width, 0)
	row.add_child(side)
	if _place_id == HFRealmMapView.HOME:
		_describe_home(side, width)
	else:
		_describe_place(side, width, realm.settlement(_place_id))
	side.add_child(_heading("Lately"))
	var shown := 0
	for i in range(realm.chronicle.size() - 1, -1, -1):
		var entry: Dictionary = realm.chronicle[i]
		side.add_child(_text("%s. %s" % [realm.date_text(float(entry["day"])), entry["text"]], width, 11))
		shown += 1
		if shown >= 5:
			break

func _describe_home(side: VBoxContainer, width: float) -> void:
	side.add_child(HFUI.display_label("Hearthfall", 22))
	var count := {"ally": 0, "neutral": 0, "hostile": 0}
	for f in realm.living():
		count[realm.stance(f)] += 1
	side.add_child(_text("Your colony. %d allied, %d neutral and %d hostile factions share this land." % [count["ally"], count["neutral"], count["hostile"]], width, 13, HFUI.PARCHMENT))
	side.add_child(_text("Pick a settlement to see who holds it, what it trades, and how far it is.", width))
	var coming := HFUI.vbox(3)
	side.add_child(coming)
	for party in realm.parties:
		var line := _party_line(party)
		if not line.is_empty():
			coming.add_child(_text(line, width, 12, HFUI.RED if str(party["kind"]) == "raid" else HFUI.AMBER_LIGHT))

func _party_line(party: Dictionary) -> String:
	var days := _days(realm.days_left(party))
	var f := realm.faction(int(party["faction"]))
	match str(party["kind"]):
		"raid":
			return "Raiders from %s, %s away." % [f["name"], days]
		"call":
			return "Traders from %s, %s away." % [f["name"], days]
		"aid":
			return "Help from %s, %s away." % [f["name"], days]
		"demand":
			return "An envoy from %s, %s away." % [f["name"], days]
		"voyage", "homeward":
			var b := realm.boat(int(party["boat"]))
			return "The %s, %s from %s." % [b.get("name", "boat"), days, "port" if str(party["kind"]) == "voyage" else "home"]
	return ""

func _describe_place(side: VBoxContainer, width: float, s: Dictionary) -> void:
	var f := realm.faction(int(s["faction"]))
	var kind: Dictionary = HFRealmDefs.FACTION_KINDS[str(f["kind"])]
	side.add_child(HFUI.display_label(str(s["name"]), 22))
	side.add_child(_faction_line(f, 14))
	var founded := "Founded %s." % realm.date_text(float(s["founded"])).to_lower() if float(s["founded"]) < 0.0 else "Founded on day %d." % (int(s["founded"]) + 1)
	side.add_child(_text("%s of %d people. %s" % ["Capital" if bool(s["capital"]) else "Settlement", int(s["pop"]), founded], width, 13, HFUI.PARCHMENT))
	side.add_child(_text("Makes %s.\nWants %s." % [_names(kind["makes"]), _names(kind["wants"])], width))
	var road := realm.map.land_path(realm.map.home, s["cell"])
	var water := realm.map.water_path(realm.map.home, s["cell"]) if bool(s["port"]) else []
	var ways: Array[String] = []
	if not road.is_empty():
		ways.append("%s by road" % _days(float(road.size() - 1) / HFRealm.LAND_SPEED))
	if not water.is_empty():
		ways.append("%s by water" % _days(float(water.size() - 1) / HFRealm.SEA_SPEED))
	side.add_child(_text("No way there yet." if ways.is_empty() else "Distance: " + ", ".join(ways) + ".", width))
	side.add_child(_text(str(f["last"]), width, 12, HFUI.AMBER_LIGHT))

# -----------------------------------------------------------------------------
# Factions
# -----------------------------------------------------------------------------

func _build_factions() -> void:
	var list := _add_scroll(_body, Vector2(WIDTH, BODY_HEIGHT))
	for d in realm.demands:
		_add_demand(list, d)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	list.add_child(grid)
	var here := realm.living()
	here.sort_custom(func(a, b): return float(a["standing"]) > float(b["standing"]))
	for f in here:
		_add_faction_card(grid, f)
	var fallen := realm.factions.filter(func(f): return not bool(f["alive"]))
	if not fallen.is_empty():
		list.add_child(_text("Gone from the world: %s." % ", ".join(fallen.map(func(f): return str(f["name"]))), WIDTH - 30.0))

func _add_demand(list: VBoxContainer, d: Dictionary) -> void:
	var f := realm.faction(int(d["faction"]))
	var panel := HFUI.panel(Color("#33201b"), HFUI.RUST, 10.0, 2)
	list.add_child(panel)
	var row := HFUI.hbox(10)
	panel.add_child(row)
	var words := _text("", 640, 14, HFUI.PARCHMENT)
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(words)
	_live.append(func(): words.text = "%s demand %s. They will wait %s more." % [f["name"], HFRealmDefs.goods_text(d["goods"]), _days(float(d["until"]) - realm.day)])
	var id := int(d["id"])
	var pay := _wide("PAY FOR TEN QUIET DAYS", func(): _answer(realm.pay_demand(id)))
	row.add_child(pay)
	_live.append(func():
		pay.disabled = not sim.has_resources(d["goods"])
		pay.tooltip_text = "The stores do not hold enough to pay." if pay.disabled else "")
	row.add_child(_wide("REFUSE", func(): _answer(realm.refuse_demand(id)), "", true))

func _add_faction_card(grid: GridContainer, f: Dictionary) -> void:
	var width := (WIDTH - 34.0) * 0.5
	var card := _box(grid, width)
	var inside := width - 22.0
	card.add_child(_faction_line(f))
	var kind: Dictionary = HFRealmDefs.FACTION_KINDS[str(f["kind"])]
	card.add_child(_text("\"%s\"  Led by %s." % [kind["creed"], f["leader"]], inside, 12, HFUI.PARCHMENT))
	var held := realm.holdings(f)
	var people := 0
	for s in held:
		people += int(s["pop"])
	card.add_child(_text("%d settlement%s, %d people, strength %d. Makes %s. Wants %s." % [
		held.size(), "" if held.size() == 1 else "s", people, int(realm.strength(f)), _names(kind["makes"]), _names(kind["wants"])], inside))
	var foes := realm.enemies_of(f)
	if not foes.is_empty():
		card.add_child(_text("At war with %s." % ", ".join(foes.map(func(other): return str(other["name"]))), inside, 12, HFUI.RED))
	card.add_child(_text(str(f["last"]), inside, 12, HFUI.AMBER_LIGHT))
	var row := HFUI.hbox(6)
	card.add_child(row)
	var id := int(f["id"])
	var gift := _wide("SEND A GIFT", func(): _answer(realm.send_gift(id)))
	row.add_child(gift)
	_live.append(func():
		var error := realm.gift_error(f)
		gift.disabled = not error.is_empty()
		gift.tooltip_text = error if gift.disabled else "Sends %s." % HFRealmDefs.goods_text(realm.gift_for(f)))
	if realm.stance(f) == "ally":
		var help := _wide("ASK FOR HELP", func(): _answer(realm.ask_help(id)))
		row.add_child(help)
		_live.append(func():
			var error := realm.help_error(f)
			help.disabled = not error.is_empty()
			help.tooltip_text = error if help.disabled else "They send fighters if raiders are about, and food if not. It costs some goodwill.")

# -----------------------------------------------------------------------------
# Trade
# -----------------------------------------------------------------------------

func _callers() -> Array:
	return realm.visits.filter(func(v): return realm.can_trade(v))

func _clear_table() -> void:
	_give = {}
	_take = {}
	_hull = ""

func _build_trade(callers: Array) -> void:
	if callers.is_empty():
		_visit_id = -1
		_clear_table()
		var box := _box(_body, WIDTH)
		box.add_child(HFUI.display_label("Nobody is here to trade", 22))
		box.add_child(_text("Neutral and allied factions send a caravan up the trail every few days. Build a dock at the water's edge and trading boats will come too, some with boats for sale. Once you own a boat you can carry goods to any friendly port yourself.", WIDTH - 40.0, 14, HFUI.PARCHMENT))
		for party in realm.parties:
			if str(party["kind"]) == "call":
				box.add_child(_text(_party_line(party), WIDTH - 40.0, 13, HFUI.AMBER_LIGHT))
		return
	if not callers.any(func(v): return int(v["id"]) == _visit_id):
		_visit_id = int(callers[0]["id"])
		_clear_table()
	var v := realm.visit(_visit_id)
	var f := realm.faction(int(v["faction"]))
	var who := HFUI.hbox(8)
	_body.add_child(who)
	for caller in callers:
		var other := realm.faction(int(caller["faction"]))
		var pick := HFUI.button("%s, %s" % [other["name"], "by boat" if bool(caller["water"]) else "by road"], 0, 12)
		pick.toggle_mode = true
		pick.set_pressed_no_signal(int(caller["id"]) == _visit_id)
		pick.add_theme_color_override("font_pressed_color", HFUI.AMBER_LIGHT)
		var id := int(caller["id"])
		pick.pressed.connect(func():
			_visit_id = id
			_clear_table()
			_built_for = ""
			refresh())
		who.add_child(pick)
	var mark: Dictionary = STANCE[realm.stance(f)]
	who.add_child(HFUI.medium_label("%s %+d" % [mark["text"], int(round(float(f["standing"])))], 12, mark["color"]))
	var stay := HFUI.label("", 12, HFUI.MUTED)
	who.add_child(stay)
	_live.append(func(): stay.text = "Leaving in %d hours." % maxi(1, int(ceilf(float(v["left"]) / 60.0))))
	var columns := HFUI.hbox(10)
	_body.add_child(columns)
	var half := (WIDTH - 10.0) * 0.5
	var mine := _box(columns, half, 372)
	mine.add_child(_heading("You give"))
	var stores := _add_scroll(mine, Vector2(half - 22.0, 330))
	stores.add_theme_constant_override("separation", 3)
	var wanted: Array = HFRealmDefs.FACTION_KINDS[str(f["kind"])]["wants"]
	for id in _list_stores(wanted, _give):
		stores.add_child(_good_row(id, _give, func(): return sim.resource_qty(id),
			func(): return "worth %.1f%s" % [realm.visit_price(v, id, false), ", wanted" if id in wanted else ""]))
	var theirs := _box(columns, half, 372)
	theirs.add_child(_heading("You get"))
	for id in v["stock"]:
		theirs.add_child(_good_row(str(id), _take, func(): return int(v["stock"].get(id, 0)),
			func(): return "costs %.1f" % realm.visit_price(v, str(id), true)))
	if not v["boats"].is_empty():
		theirs.add_child(_heading("Boats for sale"))
		for key in v["boats"]:
			_add_hull(theirs, v, str(key), half - 22.0)
	var foot := HFUI.hbox(10)
	_body.add_child(foot)
	var sums := HFUI.medium_label("", 15)
	sums.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	foot.add_child(sums)
	var even := _wide("ADD ENOUGH TO PAY", _make_even)
	even.tooltip_text = "Fills your side with goods they want until it covers the price."
	foot.add_child(even)
	foot.add_child(_wide("CLEAR", func():
		_clear_table()
		_built_for = ""
		refresh()))
	var deal := HFUI.primary_button("MAKE THE TRADE", 170)
	deal.pressed.connect(_strike_deal)
	foot.add_child(deal)
	_live.append(func():
		var worth := realm.deal_worth(v, _give, _take, _hull)
		var enough := float(worth["offered"]) + 0.05 >= float(worth["asked"])
		sums.text = "You offer %.1f.  They ask %.1f." % [worth["offered"], worth["asked"]]
		if enough and float(worth["offered"]) > float(worth["asked"]) + 3.0:
			sums.text += "  The rest is a gift."
		sums.add_theme_color_override("font_color", HFUI.GREEN if enough else HFUI.RUST)
		deal.disabled = not enough or (_give.is_empty() and _take.is_empty() and _hull.is_empty()))

func _add_hull(list: VBoxContainer, v: Dictionary, key: String, width: float) -> void:
	var data: Dictionary = HFRealmDefs.BOATS[key]
	var row := HFUI.hbox(8)
	list.add_child(row)
	var about := _text("%s, carries %d, costs %d. %s" % [data["name"], int(data["hold"]), int(realm.boat_price(v, key)), data["desc"]], width - 100.0, 12, HFUI.PARCHMENT)
	about.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(about)
	var pick := HFUI.button("", 88, 12)
	pick.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	pick.pressed.connect(func():
		_hull = "" if _hull == key else key
		refresh())
	row.add_child(pick)
	_live.append(func():
		var room := realm.free_berths() > 0
		pick.text = "CHOSEN" if _hull == key else "CHOOSE"
		pick.disabled = not room
		pick.tooltip_text = "" if room else "A boat needs a free berth. Build a dock at the water's edge.")

func _make_even() -> void:
	var v := realm.visit(_visit_id)
	if v.is_empty():
		return
	var wanted: Array = HFRealmDefs.FACTION_KINDS[str(realm.faction(int(v["faction"]))["kind"])]["wants"]
	var order: Array = HFRealmDefs.VALUES.keys().filter(func(id): return sim.resource_qty(id) > 0 and not _take.has(id))
	order.sort_custom(func(a, b):
		if (a in wanted) != (b in wanted):
			return a in wanted
		return sim.resource_qty(a) > sim.resource_qty(b))
	for id in order:
		var worth := realm.deal_worth(v, _give, _take, _hull)
		var short := float(worth["asked"]) - float(worth["offered"])
		if short <= 0.0:
			break
		# Half of what is in store stays home, so one press never empties the larder.
		var spare := maxi(0, sim.resource_qty(id) / 2 - int(_give.get(id, 0)))
		var amount := mini(spare, int(ceilf(short / realm.visit_price(v, id, false))))
		if amount > 0:
			_give[id] = int(_give.get(id, 0)) + amount
	var after := realm.deal_worth(v, _give, _take, _hull)
	if float(after["offered"]) + 0.05 < float(after["asked"]):
		_say("Half the stores will not cover that. Add more by hand if you mean it.", true)
	refresh()

func _strike_deal() -> void:
	var error := realm.make_deal(_visit_id, _give, _take, _hull)
	if error.is_empty():
		_clear_table()
		_answer("", "A deal is struck.")
	else:
		_answer(error)

# -----------------------------------------------------------------------------
# Boats
# -----------------------------------------------------------------------------

func _build_boats() -> void:
	if realm.boats.is_empty():
		var box := _box(_body, WIDTH)
		box.add_child(HFUI.display_label("No boats yet", 22))
		var steps := "Buy one from a trading boat on the TRADE tab. Seafaring factions bring rowboats, sloops and sometimes a cog." if sim.has_built("dock") else "Build a dock at the water's edge first. Trading boats will tie up there, and seafaring factions sell boats for goods."
		box.add_child(_text(steps, WIDTH - 40.0, 14, HFUI.PARCHMENT))
		for key in HFRealmDefs.BOATS:
			var data: Dictionary = HFRealmDefs.BOATS[key]
			box.add_child(_text("%s. Carries %d, about %d in goods. %s" % [data["name"], int(data["hold"]), int(data["price"]), data["desc"]], WIDTH - 40.0, 13))
		return
	if realm.boat(_boat_id).is_empty():
		_choose_boat(int(realm.boats[0]["id"]))
	var row := HFUI.hbox(10)
	_body.add_child(row)
	var fleet := HFUI.vbox(8)
	fleet.custom_minimum_size = Vector2(330, 0)
	row.add_child(fleet)
	fleet.add_child(_heading("%d of %d berths used" % [realm.boats.size(), realm.berth_total()]))
	for b in realm.boats:
		_add_boat_card(fleet, b, 330.0)
	var b := realm.boat(_boat_id)
	var pane := _box(row, WIDTH - 340.0, BODY_HEIGHT - 4.0)
	if str(b["state"]) == "docked":
		_build_loading(pane, b, WIDTH - 362.0)
	else:
		pane.add_child(HFUI.display_label("The %s is away" % b["name"], 22))
		pane.add_child(_text(str(b["last"]), WIDTH - 380.0, 14, HFUI.PARCHMENT))
		var when := _text("", WIDTH - 380.0, 14, HFUI.AMBER_LIGHT)
		pane.add_child(when)
		_live.append(func():
			var trip := realm.voyage_of(b)
			when.text = "" if trip.is_empty() else _party_line(trip))

func _choose_boat(id: int) -> void:
	_boat_id = id
	_port_id = -1
	_cargo = {}
	_wants = []

func _add_boat_card(fleet: VBoxContainer, b: Dictionary, width: float) -> void:
	var data: Dictionary = HFRealmDefs.BOATS[str(b["key"])]
	var card := _box(fleet, width)
	var head := HFUI.hbox(8)
	card.add_child(head)
	var name := HFUI.medium_label("%s, %s" % [b["name"], str(data["name"]).to_lower()], 15, HFUI.AMBER_LIGHT if int(b["id"]) == _boat_id else HFUI.PARCHMENT)
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(name)
	head.add_child(HFUI.label("in dock" if str(b["state"]) == "docked" else "at sea", 12, HFUI.MUTED))
	card.add_child(_text("Carries %d. Hull %d%%. %s" % [int(data["hold"]), int(b["condition"]), b["last"]], width - 22.0))
	var row := HFUI.hbox(6)
	card.add_child(row)
	var id := int(b["id"])
	if id != _boat_id:
		row.add_child(_wide("CHOOSE", func():
			_choose_boat(id)
			_built_for = ""
			refresh()))
	if str(b["state"]) == "docked" and float(b["condition"]) < 99.5:
		row.add_child(_wide("REPAIR FOR %s" % HFRealmDefs.goods_text(realm.repair_cost(b)).to_upper(), func(): _answer(realm.repair_boat(id), "She is sound again.")))

func _build_loading(pane: VBoxContainer, b: Dictionary, width: float) -> void:
	var data: Dictionary = HFRealmDefs.BOATS[str(b["key"])]
	var ports := realm.ports_for(b)
	if ports.is_empty():
		pane.add_child(_text("No friendly port can be reached by water. Make peace with a seafaring faction first.", width, 14, HFUI.PARCHMENT))
		return
	if not ports.any(func(p): return int(p["settlement"]) == _port_id):
		_port_id = int(ports[0]["settlement"])
		_wants = []
	pane.add_child(_heading("Sail to"))
	var choices := HFlowContainer.new()
	choices.custom_minimum_size = Vector2(width, 0)
	choices.add_theme_constant_override("h_separation", 6)
	choices.add_theme_constant_override("v_separation", 6)
	pane.add_child(choices)
	for entry in ports.slice(0, 8):
		var place := realm.settlement(int(entry["settlement"]))
		var pick := HFUI.button("%s, %s" % [place["name"], _days(float(entry["days"]))], 0, 12)
		pick.toggle_mode = true
		pick.set_pressed_no_signal(int(place["id"]) == _port_id)
		pick.add_theme_color_override("font_pressed_color", HFUI.AMBER_LIGHT)
		pick.tooltip_text = str(realm.faction(int(place["faction"]))["name"])
		var id := int(place["id"])
		pick.pressed.connect(func():
			_port_id = id
			_wants = []
			_built_for = ""
			refresh())
		choices.add_child(pick)
	var s := realm.settlement(_port_id)
	var f := realm.faction(int(s["faction"]))
	var kind: Dictionary = HFRealmDefs.FACTION_KINDS[str(f["kind"])]
	pane.add_child(_text("%s, held by %s. They want %s." % [s["name"], f["name"], _names(kind["wants"])], width, 12, HFUI.PARCHMENT))
	pane.add_child(_heading("Load"))
	var list := _add_scroll(pane, Vector2(width, 176))
	list.add_theme_constant_override("separation", 3)
	for id in _list_stores(kind["wants"], _cargo):
		list.add_child(_good_row(id, _cargo, func(): return sim.resource_qty(id),
			func(): return "sells for %.1f%s" % [realm.price(s, id, false), ", wanted" if id in kind["wants"] else ""]))
	pane.add_child(_heading("Bring back"))
	var goods := HFlowContainer.new()
	goods.custom_minimum_size = Vector2(width, 0)
	goods.add_theme_constant_override("h_separation", 6)
	goods.add_theme_constant_override("v_separation", 6)
	pane.add_child(goods)
	var offered: Array = Array(kind["makes"]).duplicate()
	for id in HFRealmDefs.VALUES:
		if not id in offered and float(s["stock"].get(id, 0.0)) >= 6.0 and not id in kind["wants"]:
			offered.append(id)
	for id in offered.slice(0, 9):
		var pick := HFUI.button("%s %.1f" % [HFDefs.resource_name(id), realm.price(s, id, true)], 0, 12)
		pick.custom_minimum_size.y = 28
		pick.toggle_mode = true
		pick.set_pressed_no_signal(id in _wants)
		pick.add_theme_color_override("font_pressed_color", HFUI.AMBER_LIGHT)
		pick.pressed.connect(func():
			if id in _wants:
				_wants.erase(id)
			else:
				_wants.append(id)
			refresh())
		goods.add_child(pick)
	var foot := HFUI.hbox(10)
	pane.add_child(foot)
	var sums := _text("", width - 150.0, 12, HFUI.PARCHMENT)
	sums.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	foot.add_child(sums)
	var sail := HFUI.primary_button("CAST OFF", 130)
	foot.add_child(sail)
	var boat_id := int(b["id"])
	sail.pressed.connect(func():
		var error := realm.send_boat(boat_id, _port_id, _cargo, _wants)
		if error.is_empty():
			_cargo = {}
			_wants = []
			_answer("", "The %s casts off." % b["name"])
		else:
			_answer(error))
	_live.append(func():
		var load := 0
		var worth := 0.0
		for id in _cargo:
			load += int(_cargo[id])
			worth += realm.price(s, str(id), false) * int(_cargo[id])
		var error := realm.sail_error(b, _port_id, _cargo)
		sail.disabled = not error.is_empty()
		var bring := "whatever they make" if _wants.is_empty() else _names(_wants)
		sums.text = "Hold %d of %d, worth about %d there. The crew eats %d food and brings back %s." % [load, int(data["hold"]), int(worth), int(data["provisions"]), bring]
		if not error.is_empty() and load > 0:
			sums.text = error
		sums.add_theme_color_override("font_color", HFUI.RUST if not error.is_empty() and load > 0 else HFUI.PARCHMENT))

# -----------------------------------------------------------------------------
# Chronicle
# -----------------------------------------------------------------------------

func _build_chronicle() -> void:
	var row := HFUI.hbox(6)
	_body.add_child(row)
	for key in ["all"] + NOTE_TYPES.keys():
		var pick := HFUI.button("ALL" if key == "all" else str(NOTE_TYPES[key][0]), 0, 12)
		pick.toggle_mode = true
		pick.set_pressed_no_signal(key == _notes_shown)
		pick.add_theme_color_override("font_pressed_color", HFUI.AMBER_LIGHT)
		pick.pressed.connect(func():
			_notes_shown = key
			refresh())
		row.add_child(pick)
	var list := _add_scroll(_body, Vector2(WIDTH, BODY_HEIGHT - 46.0))
	list.add_theme_constant_override("separation", 4)
	for i in range(realm.chronicle.size() - 1, -1, -1):
		var entry: Dictionary = realm.chronicle[i]
		var type := str(entry["type"])
		if _notes_shown != "all" and type != _notes_shown:
			continue
		var line := HFUI.hbox(10)
		list.add_child(line)
		var when := HFUI.label(realm.date_text(float(entry["day"])), 12, HFUI.SUBTLE)
		when.custom_minimum_size = Vector2(96, 0)
		line.add_child(when)
		var kind := HFUI.medium_label(str(NOTE_TYPES[type][0]), 11, NOTE_TYPES[type][1])
		kind.custom_minimum_size = Vector2(80, 0)
		line.add_child(kind)
		line.add_child(_text(str(entry["text"]), WIDTH - 230.0, 13, HFUI.PARCHMENT))
	if list.get_child_count() == 0:
		list.add_child(_text("Nothing of that sort has happened yet.", 400.0, 13))
