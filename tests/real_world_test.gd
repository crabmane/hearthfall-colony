extends SceneTree
## Checks the colony's link to the real world: the clock and calendar, the
## settings it keeps, and its weather lookups. The lookups go to a pretend
## weather service that runs inside this test, so nothing here uses the internet.
##
##   godot --headless --path . --script tests/real_world_test.gd

const RealWorldScript := preload("res://autoload/real_world.gd")
const StubWebServer := preload("res://tests/stub_web_server.gd")

const IP_PATH := "/ip/"
const SEARCH_PATH := "/v1/search"
const FORECAST_PATH := "/v1/forecast"
const IP_REQUEST := "/ip/?fields=success,message,city,region,country_code,latitude,longitude"
const BERLIN_REQUEST := "/v1/search?name=Berlin&count=100&language=en&format=json"
const NO_INTERNET := "No internet right now."
const NO_PROPER_ANSWER := "The weather service did not answer properly."
const NO_IDEA_WHERE := "Could not work out where this computer is. Type your city instead."
## Half past two at night in Greenwich on 22 December 2026. Six hours to the
## west, where these tests put the computer, it is still the evening before.
const WINTER_NIGHT := "2026-12-22T02:30:00"
const SIX_HOURS_WEST := -6.0
const SETTLE_MSEC := 8000
const MOMENT_MSEC := 300
const WATCHDOG_SECONDS := 120.0

## What the address service says for a computer in Austin, and for one in Sydney.
const AUSTIN := {"success": true, "city": "Austin", "region": "Texas", "country_code": "US", "latitude": 30.267153, "longitude": -97.743057}
const SYDNEY := {"success": true, "city": "Sydney", "region": "New South Wales", "country_code": "AU", "latitude": -33.86882, "longitude": 151.20929}
## The same Austin as the game keeps it between sessions.
const SAVED_AUSTIN := {"name": "Austin, Texas, US", "latitude": 30.27, "longitude": -97.74, "source": "ip"}
## The ten places called Berlin that the place-finding service listed first in
## December 2026, cut down to the fields the game reads.
const BERLINS := [
	{"name": "Berlin", "latitude": 52.52437, "longitude": 13.41053, "country_code": "DE", "country": "Germany", "admin1": "State of Berlin"},
	{"name": "Berlin", "latitude": 44.46867, "longitude": -71.18508, "country_code": "US", "country": "United States", "admin1": "New Hampshire"},
	{"name": "Berlin", "latitude": 39.79123, "longitude": -74.92905, "country_code": "US", "country": "United States", "admin1": "New Jersey"},
	{"name": "Berlin", "latitude": 43.96804, "longitude": -88.94345, "country_code": "US", "country": "United States", "admin1": "Wisconsin"},
	{"name": "Berlin", "latitude": 38.32262, "longitude": -75.21769, "country_code": "US", "country": "United States", "admin1": "Maryland"},
	{"name": "Berlin", "latitude": 42.3812, "longitude": -71.63701, "country_code": "US", "country": "United States", "admin1": "Massachusetts"},
	{"name": "Berlin", "latitude": 39.92064, "longitude": -78.9578, "country_code": "US", "country": "United States", "admin1": "Pennsylvania"},
	{"name": "Berlin", "latitude": 40.56117, "longitude": -81.7943, "country_code": "US", "country": "United States", "admin1": "Ohio"},
	{"name": "Berlin", "latitude": 54.00603, "longitude": 61.19308, "country_code": "RU", "country": "Russia", "admin1": "Chelyabinsk Oblast"},
	{"name": "Berlin", "latitude": 31.06824, "longitude": -83.62378, "country_code": "US", "country": "United States", "admin1": "Georgia"},
]
## Written by hand in the same shape, for the short forms people type.
const LONDONS := [
	{"name": "London", "latitude": 51.50853, "longitude": -0.12574, "country_code": "GB", "country": "United Kingdom", "admin1": "England"},
	{"name": "London", "latitude": 42.98339, "longitude": -81.23304, "country_code": "CA", "country": "Canada", "admin1": "Ontario"},
	{"name": "London", "latitude": 37.12898, "longitude": -84.08326, "country_code": "US", "country": "United States", "admin1": "Kentucky"},
	{"name": "London", "latitude": 39.88645, "longitude": -83.44825, "country_code": "US", "country": "United States", "admin1": "Ohio"},
]
const SAO_PAULO := [
	{"name": "São Paulo", "latitude": -23.5475, "longitude": -46.63611, "country_code": "BR", "country": "Brazil", "admin1": "São Paulo"},
]

var _failures: int = 0
var _server: StubWebServer
## An address on this computer where nothing is listening.
var _dead_address: String = ""
## The time the worlds under test believe it is, in Unix seconds.
var _now: float = 0.0
var _files: Array[String] = []
var _finished: Array[bool] = []
var _changes: int = 0
var _mark: int = 0

func _initialize() -> void:
	_server = StubWebServer.new()
	_server.start()
	_dead_address = _closed_address()
	_now = float(Time.get_unix_time_from_datetime_string(WINTER_NIGHT))
	# The game's own link to the real world loads with the project. Keep it
	# away from the player's settings and from the internet.
	var live := root.get_node_or_null("RealWorld")
	if live != null:
		live.set("settings_path", _settings_path("autoload"))
		live.set("ip_lookup_url", _dead_address + IP_PATH)
		live.set("geocoding_url", _dead_address + SEARCH_PATH)
		live.set("forecast_url", _dead_address + FORECAST_PATH)
	# A lookup that never ends must fail the run, not hang it.
	create_timer(WATCHDOG_SECONDS).timeout.connect(_give_up)
	call_deferred("_run")

func _check(ok: bool, what: String) -> void:
	if not ok:
		_failures += 1
		print("REAL_WORLD_FAIL ", what)

## Like _check for two values that should match. Says what came instead.
func _same(got: Variant, wanted: Variant, what: String) -> void:
	var ok := false
	if (got is int or got is float) and (wanted is int or wanted is float):
		ok = is_equal_approx(float(got), float(wanted))
	else:
		ok = typeof(got) == typeof(wanted) and got == wanted
	if not ok:
		_failures += 1
		print("REAL_WORLD_FAIL ", what, ": got ", got, ", wanted ", wanted)

func _give_up() -> void:
	print("REAL_WORLD_FAILED the run did not finish in %d seconds" % int(WATCHDOG_SECONDS))
	quit(1)

func _run() -> void:
	root.add_child(_server)
	_check(_server.port > 0, "the pretend weather service is listening")

	for part: Callable in [
		_check_seasons, _check_weather_codes, _check_clock, _check_settings, _check_damaged_settings,
		_check_city_picking, _check_lookup_by_address, _check_lookup_by_city, _check_city_not_found,
		_check_bad_answers, _check_offline, _check_report_age, _check_modes_and_the_network,
		_check_what_was_sent,
	]:
		# A part that crashes gives nothing back, and its later checks never run.
		var finished: Variant = await part.call()
		_check(finished == true, "%s runs to its end" % part.get_method())

	_tidy()
	if _failures == 0:
		print("REAL_WORLD_OK")
	else:
		print("REAL_WORLD_FAILED ", _failures)
	quit(1 if _failures > 0 else 0)

# -----------------------------------------------------------------------------
# The clock and the calendar
# -----------------------------------------------------------------------------

func _check_seasons() -> bool:
	var north := [3, 3, 0, 0, 0, 1, 1, 1, 2, 2, 2, 3]
	var south := [1, 1, 2, 2, 2, 3, 3, 3, 0, 0, 0, 1]
	for month in range(1, 13):
		var month_name := str(ColonySim.MONTH_NAMES[month - 1])
		_same(RealWorldScript.season_for(month, false), north[month - 1], "%s is %s north of the equator" % [month_name, str(HFDefs.SEASONS[north[month - 1]]).to_lower()])
		_same(RealWorldScript.season_for(month, true), south[month - 1], "%s is %s south of the equator" % [month_name, str(HFDefs.SEASONS[south[month - 1]]).to_lower()])
	return true

func _check_weather_codes() -> bool:
	# The weather service names the sky with a number. These are all the
	# numbers it documents, by the colony weather they turn into.
	var kinds := {
		"clear": [0, 1, 2],
		"overcast": [3],
		"fog": [45, 48],
		"rain": [51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 80, 81, 82],
		"snow": [71, 73, 75, 77, 85, 86],
		"storm": [95, 96, 99],
	}
	for kind: String in kinds:
		for code: int in kinds[kind]:
			_same(RealWorldScript.weather_for(code, 10.0, 5.0), kind, "weather code %d is %s" % [code, kind])
	_same(RealWorldScript.weather_for(4, 10.0, 5.0), "overcast", "a weather code nobody has heard of counts as overcast")
	for code in range(-1, 101):
		_check(HFDefs.WEATHER.has(RealWorldScript.weather_for(code, 10.0, 5.0)), "weather code %d gives a kind of weather the colony has" % code)

	# A gale is a storm whatever the sky looks like, except in snow.
	for code: int in [0, 3, 45, 61]:
		_same(RealWorldScript.weather_for(code, 10.0, 62.0), "storm", "weather code %d in a gale is a storm" % code)
	_same(RealWorldScript.weather_for(0, 10.0, 61.9), "clear", "a wind just short of a gale is not a storm")
	_same(RealWorldScript.weather_for(71, -5.0, 80.0), "snow", "a blizzard is still snow")

	# Only a clear sky makes a heatwave.
	_same(RealWorldScript.weather_for(0, 32.0, 5.0), "heatwave", "a clear sky at 32 degrees is a heatwave")
	_same(RealWorldScript.weather_for(1, 31.9, 5.0), "clear", "a clear sky just under 32 degrees is only clear")
	_same(RealWorldScript.weather_for(3, 35.0, 5.0), "overcast", "a hot grey day is not a heatwave")
	_same(RealWorldScript.weather_for(61, 35.0, 5.0), "rain", "hot rain is still rain")
	_same(RealWorldScript.weather_for(0, 35.0, 70.0), "storm", "a hot gale is a storm, not a heatwave")
	return true

func _check_clock() -> bool:
	var world := _new_world("clock")
	_set_clock(world, WINTER_NIGHT, SIX_HOURS_WEST)
	_same(world.sky_snapshot(), {"real": true, "year": 2026, "month": 12, "day": 21, "hour": 20, "minute": 30, "second": 0, "season": 3, "place": ""},
		"six hours west of Greenwich it is still the evening of 21 December, in winter, with no weather report")
	world.set_hemisphere("south")
	_same(world.sky_snapshot()["season"], 1, "the same evening is in summer south of the equator")
	world.set_hemisphere("auto")

	_set_clock(world, "2027-01-01T03:00:00", SIX_HOURS_WEST)
	_same(_date_and_hour(world), [2026, 12, 31, 21], "the new year has not arrived yet six hours west of Greenwich")
	_set_clock(world, "2026-02-28T20:00:00", 9.0)
	_same(_date_and_hour(world), [2026, 3, 1, 5], "nine hours east it is already the first of March")
	_same(world.sky_snapshot()["season"], 0, "and so already spring")
	_set_clock(world, "2028-02-29T12:00:00", 0.0)
	_same(_date_and_hour(world), [2028, 2, 29, 12], "a leap day is on the calendar")
	_set_clock(world, "2026-06-21T12:00:00", 5.5)
	_same([world.sky_snapshot()["hour"], world.sky_snapshot()["minute"]], [17, 30], "a time zone half an hour off the hour is followed to the minute")
	_now += 59.9
	_same([world.sky_snapshot()["minute"], world.sky_snapshot()["second"]], [30, 59], "part of a second does not push the clock on")

	world.set_mode("off")
	_same(world.sky_snapshot(), {"real": false}, "with the real sky switched off the colony is told to keep its own clock")
	_same(world.status_text(), "The colony keeps its own clock, seasons and weather.", "the settings screen says the colony keeps its own sky")

	# With nothing set by a test, the sky must agree with the computer it runs on.
	world.set_mode("clock")
	world.clock_override = Callable()
	world.utc_offset_override = null
	var before := Time.get_datetime_dict_from_system(false)
	var sky := world.sky_snapshot()
	var after := Time.get_datetime_dict_from_system(false)
	_check(_same_minute(sky, before) or _same_minute(sky, after), "left alone, the sky shows this computer's own date, hour and minute")
	world.free()
	_now = float(Time.get_unix_time_from_datetime_string(WINTER_NIGHT))
	return true

# -----------------------------------------------------------------------------
# Settings kept between sessions
# -----------------------------------------------------------------------------

func _check_settings() -> bool:
	var world := _new_world("settings")
	_check(_is_untouched(world), "a first run follows the clock, with no city, no place and no weather report")
	_same(world.status_text(), "The sky follows this computer's clock and calendar. Nothing is sent over the internet.", "the settings screen says the clock needs no internet")

	_changes = 0
	world.changed.connect(func() -> void: _changes += 1)
	world.set_mode("sideways")
	_check(world.mode == "clock" and not world.asked and _changes == 0 and not FileAccess.file_exists(world.settings_path), "a mode that does not exist is ignored")
	world.mark_asked()
	_check(world.asked and _changes == 1, "answering the question about real weather is noted")
	world.mark_asked()
	_same(_changes, 1, "answering it a second time changes nothing")
	world.set_hemisphere("south")
	world.set_hemisphere("east")
	_same(world.hemisphere, "south", "a half of the world that does not exist is ignored")
	world.set_city("  Austin, TX  ")
	_same(world.city, "Austin, TX", "spaces around a typed city are dropped")

	var again := _new_world("settings", true)
	_check(again.mode == "clock" and again.asked and again.hemisphere == "south" and again.city == "Austin, TX", "the settings come back after a restart")
	again.free()

	world.set_city("x".repeat(200))
	_same(world.city.length(), RealWorldScript.MAX_CITY_LENGTH, "a very long city name is cut short")
	world.set_mode("off")
	again = _new_world("settings", true)
	_same(again.mode, "off", "switching the real sky off is remembered")
	_same(again.city.length(), RealWorldScript.MAX_CITY_LENGTH, "and so is the shortened city")
	again.free()
	world.free()
	return true

func _check_damaged_settings() -> bool:
	var damaged := {
		"that is not JSON": "the sky is {falling",
		"that is empty": "",
		"that holds a list": "[1, 2]",
		"from a newer version of the game": JSON.stringify({"version": 2, "mode": "off", "asked": true, "city": "Austin, TX"}),
		"with no version": JSON.stringify({"mode": "off", "asked": true}),
		"with the wrong kind of value everywhere": JSON.stringify({"version": 1, "mode": 5, "asked": "yes", "city": 12, "hemisphere": "up", "place": "here", "report": 7}),
	}
	for what: String in damaged:
		var world := _world_from_text("damaged", damaged[what])
		_check(_is_untouched(world), "a settings file %s leaves everything as on a first run" % what)
		world.free()

	var short := _world_from("saved", {"version": 1, "mode": "off"})
	_check(short.mode == "off" and not short.asked and short.city == "" and short.hemisphere == "auto", "a settings file with one setting is read, and the rest start as usual")
	short.free()

	# A place is only kept when it is somewhere on the globe.
	var lost := {
		"north of the north pole": {"name": "Nowhere", "latitude": 95.0, "longitude": 10.0, "source": "ip"},
		"past the far side of the world": {"name": "Nowhere", "latitude": 10.0, "longitude": 181.0, "source": "ip"},
		"found in a way the game never uses": {"name": "Austin", "latitude": 30.27, "longitude": -97.74, "source": "gps"},
		"with no position": {"name": "Austin", "source": "ip"},
		"with its position in words": {"name": "Austin", "latitude": "north", "longitude": "west", "source": "ip"},
	}
	for what: String in lost:
		var world := _world_from("saved", {"version": 1, "place": lost[what]})
		_check(world.place.is_empty(), "a saved place %s is dropped" % what)
		world.free()
	var orphan := _world_from("saved", {"version": 1, "city": "", "place": {"name": "Berlin, New Hampshire, US", "latitude": 44.47, "longitude": -71.19, "source": "city", "query": "Berlin, NH"}})
	_check(orphan.place.is_empty(), "a place found for a typed city is dropped once no city is typed")
	orphan.free()
	var kept := _world_from("saved", {"version": 1, "place": SAVED_AUSTIN})
	_same(kept.place_name(), "Austin, Texas, US", "a good saved place comes back")
	kept.free()
	var nameless := _world_from("saved", {"version": 1, "place": {"latitude": 30.267153, "longitude": -97.743057, "source": "ip"}})
	_same(nameless.place_name(), "30.27, -97.74", "a place with no name goes by its rounded position")
	nameless.free()

	# A weather report is only kept when it is for the saved place.
	var snow := {"weather": "snow", "temperature": 3.2, "fetched_at": _now - 600.0, "latitude": 30.27, "longitude": -97.74}
	var elsewhere := snow.duplicate()
	elsewhere["latitude"] = 44.47
	var tornado := snow.duplicate()
	tornado["weather"] = "tornado"
	var no_temperature := snow.duplicate()
	no_temperature.erase("temperature")
	var useless := {"for somewhere else": elsewhere, "of weather the colony does not have": tornado, "with no temperature": no_temperature}
	for what: String in useless:
		var world := _world_from("saved", {"version": 1, "place": SAVED_AUSTIN, "report": useless[what]})
		_check(world.report.is_empty(), "a saved weather report %s is dropped" % what)
		world.free()
	var placeless := _world_from("saved", {"version": 1, "report": snow})
	_check(placeless.report.is_empty(), "a saved weather report with no place to go with it is dropped")
	placeless.free()
	var whole := _world_from("saved", {"version": 1, "place": SAVED_AUSTIN, "report": snow})
	_same(whole.report, snow, "a good saved weather report comes back")
	_check(not whole.sky_snapshot().has("weather"), "but the colony is not shown it while real weather is switched off")
	whole.free()
	return true

# -----------------------------------------------------------------------------
# Choosing among towns of the same name
# -----------------------------------------------------------------------------

func _check_city_picking() -> bool:
	var picker: RealWorldScript = RealWorldScript.new()
	# What is typed after "Berlin," and the place it should find. Georgia is
	# the American state here: none of these Berlins is in the country.
	var berlins := {
		"": "Berlin, State of Berlin, DE",
		"Germany": "Berlin, State of Berlin, DE",
		"DE": "Berlin, State of Berlin, DE",
		"de": "Berlin, State of Berlin, DE",
		"NH": "Berlin, New Hampshire, US",
		"nh": "Berlin, New Hampshire, US",
		"N.H.": "Berlin, New Hampshire, US",
		"New Hampshire": "Berlin, New Hampshire, US",
		"NH, USA": "Berlin, New Hampshire, US",
		"N.H., U.S.A.": "Berlin, New Hampshire, US",
		"New Hampshire, United States": "Berlin, New Hampshire, US",
		"NH, America": "Berlin, New Hampshire, US",
		"US": "Berlin, New Hampshire, US",
		"WI": "Berlin, Wisconsin, US",
		"Georgia": "Berlin, Georgia, US",
		"GA": "Berlin, Georgia, US",
		"Russia": "Berlin, Chelyabinsk Oblast, RU",
		"France": "",
		"TX": "",
		"NH, Germany": "",
		"Narnia": "",
	}
	for typed: String in berlins:
		_same(str(picker._pick_city(BERLINS, typed).get("name", "")), berlins[typed], _picking("Berlin", typed, berlins[typed]))
	var new_hampshire := picker._pick_city(BERLINS, "NH")
	_same(new_hampshire.get("latitude"), 44.47, "the town's place north is kept to two decimal places")
	_same(new_hampshire.get("longitude"), -71.19, "and so is its place east")
	_same(new_hampshire.get("source"), "city", "and it is marked as found by a typed city")

	var londons := {
		"UK": "London, England, GB",
		"Britain": "London, England, GB",
		"England": "London, England, GB",
		"ON": "London, Ontario, CA",
		"Canada": "London, Ontario, CA",
		"CA": "London, Ontario, CA",
		"ON, Canada": "London, Ontario, CA",
		"KY": "London, Kentucky, US",
		"Ohio, USA": "London, Ohio, US",
		"ON, US": "",
	}
	for typed: String in londons:
		_same(str(picker._pick_city(LONDONS, typed).get("name", "")), londons[typed], _picking("London", typed, londons[typed]))

	# The service's list is not trusted to be tidy.
	var untidy := [7, "Berlin", null, {"name": "No position"}, {"name": "Off the map", "latitude": 91.0, "longitude": 0.0}, {"name": "Real", "latitude": 10.0, "longitude": 20.0, "country_code": "xx"}]
	_same(str(picker._pick_city(untidy, "").get("name", "")), "Real, XX", "entries that are not places, or have no real position, are passed over")
	_check(picker._pick_city([], "").is_empty(), "an empty list finds nothing")
	picker.free()
	return true

# -----------------------------------------------------------------------------
# Weather lookups, against the pretend weather service
# -----------------------------------------------------------------------------

func _check_lookup_by_address() -> bool:
	var world := _new_world("by_address")
	_now += 0.25
	_answer_ip(AUSTIN)
	_answer_forecast(3.2, 71, 9.4)
	_begin()
	world.set_mode("weather")
	_check(world.busy, "switching real weather on starts a lookup at once")
	_same(world.status_text(), "Looking up the weather…", "the settings screen says a lookup is under way")
	world.set_mode("weather")
	world.refresh()
	await _settle(world, "the first weather lookup")
	_same(_finished, [true], "the lookup ends once, with a weather report")
	_same(_asked(), [IP_REQUEST, _forecast_request("30.27", "-97.74")], "it asks where this computer is, then for the weather there, and nothing twice")
	_same(world.place_name(), "Austin, Texas, US", "the place is named by town, state and country")
	_same(world.place.get("latitude"), 30.27, "its place north is kept to two decimal places")
	_same(world.place.get("longitude"), -97.74, "and so is its place east")
	_same(world.place.get("source"), "ip", "and it is marked as found by internet address")
	_same(world.report.get("weather"), "snow", "light snow in the report is snow in the colony")
	_same(world.report.get("temperature"), 3.2, "the temperature is taken as reported")
	var sky := world.sky_snapshot()
	_check(sky.get("weather") == "snow" and is_equal_approx(float(sky.get("temperature", 0.0)), 3.2) and sky.get("place") == "Austin, Texas, US", "the colony is shown the weather, the temperature and the place")
	_same(world.status_text(), "Austin, Texas, US: 3°C, snow. Updated just now.", "the settings screen sums up the weather")
	_check(_due_in(world, RealWorldScript.REFRESH_SECONDS), "the next lookup is due in a quarter of an hour")
	_check(world.asked, "choosing real weather counts as answering the question about it")
	_same(world.last_error, "", "nothing is reported as wrong")

	_begin()
	world.refresh()
	await _settle(world, "a second lookup in the same session")
	_same(_asked(), [_forecast_request("30.27", "-97.74")], "later lookups in a session only ask for the weather")

	# When the wait is over the game looks again by itself. The wait is cut
	# short here so the test does not sit through a quarter of an hour.
	_begin()
	world._timer.start(0.2)
	await _wait_until(func() -> bool: return not _asked().is_empty())
	await _settle(world, "the lookup the game starts by itself")
	_same(_asked(), [_forecast_request("30.27", "-97.74")], "when the wait is over the game fetches the weather again by itself")
	_check(_finished == [true] and _due_in(world, RealWorldScript.REFRESH_SECONDS), "and then waits another quarter of an hour")

	# A new session finds the report on disk and uses it straight away.
	_answer_forecast(-1.0, 3, 20.0)
	_begin()
	var next_session := _new_world("by_address", true)
	_check(next_session.sky_snapshot().get("weather") == "snow", "after a restart the last report is used at once")
	_check(absf(float(next_session.report.get("fetched_at", 0.0)) - _now) < 0.01, "and the time it was fetched comes back to the fraction of a second")
	await _settle(next_session, "the lookup a new session starts by itself")
	_same(_asked(), [IP_REQUEST, _forecast_request("30.27", "-97.74")], "a new session checks again where the computer is")
	_same(next_session.report.get("weather"), "overcast", "and brings in the new weather")
	_same(next_session.status_text(), "Austin, Texas, US: -1°C, overcast. Updated just now.", "a temperature below zero is shown with its minus sign")
	next_session.free()
	world.free()

	# South of the equator the seasons run half a year apart.
	var southern := _new_world("by_address_south")
	_answer_ip(SYDNEY)
	_answer_forecast(24.0, 1, 14.0)
	_begin()
	southern.set_mode("weather")
	await _settle(southern, "a weather lookup from Sydney")
	_same(_asked(), [IP_REQUEST, _forecast_request("-33.87", "151.21")], "a position south of the equator is sent with its minus sign")
	_check(southern.southern() and southern.sky_snapshot()["season"] == 1, "December in Sydney is summer")
	southern.set_hemisphere("north")
	_same(southern.sky_snapshot()["season"], 3, "unless the player sets the seasons to the northern half")
	southern.set_hemisphere("auto")
	southern.free()

	# The computer has moved since the last session.
	_answer_ip(AUSTIN)
	_answer_forecast(3.2, 71, 9.4)
	_begin()
	var moved := _new_world("by_address_south", true)
	_check(moved.place_name() == "Sydney, New South Wales, AU" and moved.sky_snapshot().get("weather") == "clear", "a new session starts from the place and weather it knew")
	await _settle(moved, "a weather lookup after the computer moved")
	_same(moved.place_name(), "Austin, Texas, US", "a computer that moved gets its new place")
	_check(moved.report.get("weather") == "snow" and is_equal_approx(float(moved.report.get("latitude", 0.0)), 30.27), "and the weather of the new place, not the old one")
	_same(moved.sky_snapshot()["season"], 3, "and the seasons of the new place")
	moved.free()
	return true

func _check_lookup_by_city() -> bool:
	var world := _new_world("by_city")
	_server.clear_answers()
	_answer_search("Berlin", BERLINS)
	_answer_search("S%C3%A3o", SAO_PAULO)
	_answer_forecast(-4.0, 3, 12.0)
	_begin()
	world.set_city("Berlin, NH")
	world.set_mode("weather")
	await _settle(world, "a weather lookup for a typed city")
	_same(_finished, [true], "a lookup for a typed city ends with a weather report")
	_same(_asked(), [BERLIN_REQUEST, _forecast_request("44.47", "-71.19")], "it asks for places with that name, then for the weather, and never where this computer is")
	_same(world.place_name(), "Berlin, New Hampshire, US", "the town in the state that was typed is chosen")
	_check(world.place.get("source") == "city" and world.place.get("query") == "Berlin, NH", "the place remembers what was typed to find it")
	_same(world.status_text(), "Berlin, New Hampshire, US: -4°C, overcast. Updated just now.", "the settings screen shows the weather there")

	_begin()
	world.refresh()
	await _settle(world, "a second lookup for the same city")
	_same(_asked(), [_forecast_request("44.47", "-71.19")], "the place is not looked up again while the city stays the same")
	_begin()
	world.set_city("berlin, nh")
	await _settle(world, "a lookup after retyping the city in small letters")
	_same(_asked(), [_forecast_request("44.47", "-71.19")], "nor when it is typed again in small letters")

	_begin()
	world.set_city("Berlin, Germany")
	_check(world.busy, "typing another city starts a lookup at once")
	await _settle(world, "a lookup for another city")
	_same(_asked(), [BERLIN_REQUEST, _forecast_request("52.52", "13.41")], "another city is looked up, with its own weather")
	_same(world.place_name(), "Berlin, State of Berlin, DE", "and becomes the place")

	_begin()
	world.set_city("São Paulo")
	await _settle(world, "a lookup for a city with an accent in its name")
	_same(_asked(), ["/v1/search?name=S%C3%A3o%20Paulo&count=100&language=en&format=json", _forecast_request("-23.55", "-46.64")], "accents and spaces in a city name are sent in a form a web address can carry")
	_same(world.place_name(), "São Paulo, BR", "a state named after its city is not said twice")
	_same(world.sky_snapshot()["season"], 1, "a typed city south of the equator brings its seasons with it")

	var again := _new_world("by_city", true)
	_check(again.city == "São Paulo" and again.place_name() == "São Paulo, BR" and again.sky_snapshot().get("weather") == "overcast", "a typed city, its place and its weather come back after a restart")
	_begin()
	await _settle(again, "the lookup a new session starts for a typed city")
	_same(_asked(), [_forecast_request("-23.55", "-46.64")], "and the place is not looked up again")
	again.free()

	_answer_ip(AUSTIN)
	_begin()
	world.set_city("")
	_check(world.place.is_empty() and world.report.is_empty(), "clearing the city drops its place and its weather")
	await _settle(world, "a lookup after clearing the city")
	_same(_asked(), [IP_REQUEST, _forecast_request("30.27", "-97.74")], "with no city the computer is found by its internet address again")
	_same(world.place_name(), "Austin, Texas, US", "and that becomes the place")
	world.free()
	return true

func _check_city_not_found() -> bool:
	var not_found := "Could not find \"Berlin, France\". Check the spelling, or add a state or country after a comma."
	var world := _new_world("no_such_city")
	_server.clear_answers()
	_answer_search("Berlin", BERLINS)
	_server.answer(SEARCH_PATH + "?name=Qwertyville", 200, JSON.stringify({"generationtime_ms": 0.4}))
	_answer_forecast(3.2, 71, 9.4)
	_begin()
	world.set_city("Berlin, France")
	world.set_mode("weather")
	await _settle(world, "a lookup for a city that is not there")
	_same(_finished, [false], "a lookup for a city that cannot be found ends with no weather report")
	_same(_asked(), [BERLIN_REQUEST], "no weather is asked for when there is no place to ask about")
	_same(world.city_problem(), not_found, "the player is told the city was not found and what to try")
	_same(world.status_text(), not_found + " " + RealWorldScript.OWN_WEATHER_NOTE, "and that the colony keeps its own weather meanwhile")
	_same(world.next_refresh_seconds(), -1.0, "the game does not keep asking for a city that is not there")
	_begin()
	world.refresh()
	await _settle(world, "another lookup for the same missing city")
	_check(_asked().is_empty() and _finished == [false], "asking again by hand sends nothing either")

	_begin()
	world.set_city("Qwertyville")
	await _settle(world, "a lookup the place-finding service has no results for")
	_same(_asked(), ["/v1/search?name=Qwertyville&count=100&language=en&format=json"], "a name the service has never heard of is asked about once")
	_same(world.city_problem(), "Could not find \"Qwertyville\". Check the spelling, or add a state or country after a comma.", "an answer with no list of places counts as not found")

	_begin()
	world.set_city("Berlin, NH")
	await _settle(world, "a lookup after fixing the city")
	_check(_finished == [true] and world.city_problem() == "" and world.place_name() == "Berlin, New Hampshire, US", "fixing the city clears the message and finds the weather")

	# With a place already known, its weather keeps coming while the city is wrong.
	_begin()
	world.set_city("Berlin, France")
	await _settle(world, "a lookup for a missing city while a place is known")
	_same(_asked(), [BERLIN_REQUEST, _forecast_request("44.47", "-71.19")], "the weather for the place already known is still fetched")
	_same(_finished, [true], "and that lookup ends with a weather report")
	_same(world.city_problem(), not_found + " Still showing Berlin, New Hampshire, US.", "the player is told which place is still showing")
	_same(world.status_text(), not_found + " Still showing Berlin, New Hampshire, US. Berlin, New Hampshire, US: 3°C, snow. Updated just now.", "and sees its weather after the message")
	world.free()
	return true

func _check_bad_answers() -> bool:
	var world := _new_world("bad_answers")
	_server.clear_answers()
	_answer_ip(AUSTIN)
	var bad := [
		["says the request made no sense", 400, JSON.stringify({"error": true, "reason": "Latitude must be in range of -90 to 90°. Given: 123.0."}), NO_PROPER_ANSWER],
		["is too busy", 429, JSON.stringify({"error": true, "reason": "Too many requests"}), "The weather service is busy. Trying again shortly."],
		["breaks down", 500, "<html>Internal Server Error</html>", NO_PROPER_ANSWER],
		["sends a web page instead", 200, "<html><body>Sign in to use this Wi-Fi</body></html>", NO_PROPER_ANSWER],
		["sends a list", 200, "[1, 2, 3]", NO_PROPER_ANSWER],
		["sends nothing", 200, "", NO_PROPER_ANSWER],
		["leaves out the weather", 200, JSON.stringify({"latitude": 30.25, "longitude": -97.75}), NO_PROPER_ANSWER],
		["leaves out the temperature", 200, JSON.stringify({"current": {"weather_code": 3, "wind_speed_10m": 4.0}}), NO_PROPER_ANSWER],
		["leaves out the kind of weather", 200, JSON.stringify({"current": {"temperature_2m": 3.0, "wind_speed_10m": 4.0}}), NO_PROPER_ANSWER],
		["gives the temperature in words", 200, JSON.stringify({"current": {"temperature_2m": "cold", "weather_code": 3}}), NO_PROPER_ANSWER],
	]
	world.set_mode("weather")
	await _settle(world, "a lookup the weather service does not know how to answer")
	_same(world.place_name(), "Austin, Texas, US", "the place is found even when its weather is not")
	_check(_due_in(world, 30.0), "after a failed lookup the game tries again in half a minute")
	for case: Array in bad:
		_server.answer(FORECAST_PATH, case[1], case[2])
		await _lookup(world, "a lookup when the weather service %s" % case[0])
		_same(_finished, [false], "a lookup ends with no report when the weather service %s" % case[0])
		_same(world.last_error, case[3], "the player is told so when the weather service %s" % case[0])
		_check(world.report.is_empty() and not world.sky_snapshot().has("weather"), "the colony keeps its own weather when the weather service %s" % case[0])
	_same(world.status_text(), NO_PROPER_ANSWER + " " + RealWorldScript.OWN_WEATHER_NOTE, "the settings screen says what went wrong and what the colony does meanwhile")

	_server.answer(FORECAST_PATH, 200, JSON.stringify({"current": {"temperature_2m": 20.0, "weather_code": 0}}))
	await _lookup(world, "a lookup the weather service answers without the wind")
	_check(_finished == [true] and world.report.get("weather") == "clear", "a report with no wind in it is still used")
	_check(world.last_error == "" and _due_in(world, RealWorldScript.REFRESH_SECONDS), "one good report clears the trouble and puts lookups back on their usual round")

	# A reply far too big to be a weather report is not read.
	_server.answer(FORECAST_PATH, 200, _forecast(3.2, 71, 9.4), 2 * RealWorldScript.MAX_BODY_BYTES)
	await _lookup(world, "a lookup answered with far too much")
	_check(_finished == [false] and world.report.get("weather") == "clear", "a reply far too big to be a weather report is turned away, and the last report kept")

	# A service that never answers is given up on. The wait is cut short here
	# so the test does not sit through all of it.
	world._http.timeout = 0.4
	_server.stay_silent(FORECAST_PATH)
	await _lookup(world, "a lookup that is never answered")
	_check(_finished == [false] and world.last_error == NO_INTERNET, "a weather service that never answers is given up on")
	world.free()

	# The address service has its own ways to fail.
	var nowhere := _new_world("bad_answers_ip")
	_server.clear_answers()
	_server.answer(IP_PATH, 200, JSON.stringify({"success": false, "message": "Reserved range"}))
	_answer_search("Berlin", BERLINS)
	_answer_forecast(3.2, 71, 9.4)
	_begin()
	nowhere.set_mode("weather")
	await _settle(nowhere, "a lookup when the address service cannot place this computer")
	_check(_finished == [false] and _asked() == [IP_REQUEST], "with no place for this computer, no weather is asked for")
	_same(nowhere.last_error, NO_IDEA_WHERE, "the player is asked to type a city instead")
	_same(nowhere.status_text(), NO_IDEA_WHERE + " " + RealWorldScript.OWN_WEATHER_NOTE, "and told the colony keeps its own weather meanwhile")
	_check(_due_in(nowhere, 30.0), "the game tries the address service again in half a minute")
	_server.answer(IP_PATH, 200, JSON.stringify({"success": true, "city": "Nowhere", "latitude": 123.0, "longitude": 10.0}))
	await _lookup(nowhere, "a lookup when the address service gives a position off the globe")
	_check(_finished == [false] and nowhere.last_error == NO_IDEA_WHERE and nowhere.place.is_empty(), "a position that is not on the globe is not believed")
	_begin()
	nowhere.set_city("Berlin, NH")
	await _settle(nowhere, "a lookup after typing a city instead")
	_check(_finished == [true] and nowhere.last_error == "" and _asked() == [BERLIN_REQUEST, _forecast_request("44.47", "-71.19")], "typing a city gets the weather without the address service")
	nowhere.free()

	_server.answer(IP_PATH, 500, "<html>Internal Server Error</html>")
	_begin()
	var known := _world_from("bad_answers_ip", {"version": 1, "mode": "weather", "asked": true, "place": SAVED_AUSTIN})
	await _settle(known, "a lookup when the address service breaks down but the place is known")
	_same(_asked(), [IP_REQUEST, _forecast_request("30.27", "-97.74")], "when the address service breaks down, the place from last time is used")
	_check(_finished == [true] and known.place_name() == "Austin, Texas, US", "and its weather arrives")
	known.free()

	# So does the place-finding service.
	var searching := _new_world("bad_answers_search")
	_server.clear_answers()
	_server.answer(SEARCH_PATH, 500, "<html>Internal Server Error</html>")
	_answer_forecast(3.2, 71, 9.4)
	_begin()
	searching.set_city("Berlin, NH")
	searching.set_mode("weather")
	await _settle(searching, "a lookup when the place-finding service breaks down")
	_check(_finished == [false] and _asked() == [BERLIN_REQUEST], "when the place-finding service breaks down the lookup stops there")
	_check(searching.last_error == NO_PROPER_ANSWER and searching.city_problem() == "", "the city is not blamed for it")
	_check(_due_in(searching, 30.0), "and the game tries again in half a minute")
	_answer_search("Berlin", BERLINS)
	await _lookup(searching, "a lookup once the place-finding service is back")
	_check(_finished == [true] and _asked() == [BERLIN_REQUEST, _forecast_request("44.47", "-71.19")], "once it is back the city is found and its weather fetched")

	# Moving to another city must never leave the last city's weather under its name.
	_server.answer(FORECAST_PATH, 500, "<html>Internal Server Error</html>")
	_begin()
	searching.set_city("Berlin, Germany")
	await _settle(searching, "a lookup for a new city whose weather cannot be fetched")
	_same(searching.place_name(), "Berlin, State of Berlin, DE", "a new city becomes the place even when its weather cannot be fetched")
	_check(_finished == [false] and searching.report.is_empty() and not searching.sky_snapshot().has("weather"), "and the last city's weather is not shown under the new city's name")
	searching.free()
	return true

func _check_offline() -> bool:
	var world := _new_world("offline")
	_point_at(world, _dead_address)
	_begin()
	world.set_mode("weather")
	await _settle(world, "a lookup with no internet")
	_same(_finished, [false], "with no internet a lookup ends with no weather report")
	_same(world.last_error, NO_INTERNET, "the player is told there is no internet")
	_same(world.status_text(), NO_INTERNET + " " + RealWorldScript.OWN_WEATHER_NOTE, "and that the colony keeps its own weather meanwhile")
	var sky := world.sky_snapshot()
	_check(sky.get("real") == true and sky.get("hour") == 20 and not sky.has("weather"), "the sky still follows the clock with no internet")
	# Nothing answered, which is often over in a moment, so the first retry is
	# quick. Each failure in a row then waits longer, up to five minutes.
	_check(_due_in(world, 3.0), "the first retry comes after three seconds")
	for wait: float in [30.0, 120.0, 300.0, 300.0]:
		await _lookup(world, "another lookup with no internet")
		_check(_finished == [false] and _due_in(world, wait), "after another failure the next retry comes after %d seconds" % int(wait))

	_point_at(world, _server.address())
	_server.clear_answers()
	_answer_ip(AUSTIN)
	_answer_forecast(3.2, 71, 9.4)
	await _lookup(world, "a lookup once the internet is back")
	_check(_finished == [true] and world.last_error == "" and _due_in(world, RealWorldScript.REFRESH_SECONDS), "once the internet is back the weather arrives and lookups return to their usual round")

	# Losing the internet does not throw away a report that is still fresh.
	var fetched := _now
	_point_at(world, _dead_address)
	_now = fetched + 600.0
	await _lookup(world, "a lookup after the internet goes again")
	_check(_finished == [false] and _due_in(world, 3.0), "a failure after a success starts the waits from three seconds again")
	_same(world.status_text(), "Austin, Texas, US: 3°C, snow. Updated 10 min ago.", "a report ten minutes old goes on being used when a lookup fails")
	_check(world.sky_snapshot().get("weather") == "snow", "and the colony is still shown its weather")
	_now = fetched + 3700.0
	_same(world.status_text(), NO_INTERNET + " " + RealWorldScript.OWN_WEATHER_NOTE, "once that report is over an hour old the player is told there is no internet")
	_now = fetched
	world.free()

	# A hiccup is over by the time of the quick second try, which nobody asks for.
	var hiccup := _new_world("hiccup")
	_point_at(hiccup, _dead_address)
	hiccup.set_mode("weather")
	await _settle(hiccup, "a lookup during a hiccup")
	_point_at(hiccup, _server.address())
	_begin()
	await _wait_until(func() -> bool: return not _finished.is_empty())
	_check(_finished == [true] and hiccup.report.get("weather") == "snow", "after a hiccup the game asks again by itself and gets the weather")
	hiccup.free()

	# A dead address has to be given up on while there is still time for the
	# others. The address service has four.
	var each := float(ProjectSettings.get_setting("network/limits/tcp/connect_timeout_seconds"))
	_check(4.0 * each < RealWorldScript.REQUEST_TIMEOUT, "one request has time to try four addresses")
	return true

func _check_report_age() -> bool:
	var world := _new_world("age")
	_server.clear_answers()
	_answer_ip(AUSTIN)
	_answer_forecast(3.2, 71, 9.4)
	world.set_mode("weather")
	await _settle(world, "a lookup to get a report to age")
	var fetched := _now
	var summary := "Austin, Texas, US: 3°C, snow. Updated %s."
	_now = fetched + 59.0
	_same(world.status_text(), summary % "just now", "a report under a minute old was updated just now")
	_now = fetched + 60.0
	_same(world.status_text(), summary % "1 min ago", "then its age is counted in minutes")
	_now = fetched + 3600.0
	_check(world.has_live_weather() and world.sky_snapshot().get("weather") == "snow", "a report is used for a whole hour")
	_same(world.status_text(), summary % "60 min ago", "and shown as an hour old at the end of it")
	_now = fetched + 3601.0
	_check(not world.has_live_weather() and not world.sky_snapshot().has("weather") and not world.sky_snapshot().has("temperature"), "after an hour the colony is no longer shown the report")
	_same(world.status_text(), RealWorldScript.OWN_WEATHER_NOTE, "and the settings screen says the colony is using its own weather")
	# A report from the future means the clock was set back.
	_now = fetched - 299.0
	_check(world.has_live_weather(), "a report is still used when the clock is set back a few minutes")
	_now = fetched - 301.0
	_check(not world.has_live_weather(), "but not when the clock is set back further")
	_now = fetched
	world.free()

	_begin()
	var young := _world_from("age", {"version": 1, "mode": "weather", "asked": true, "place": SAVED_AUSTIN,
		"report": {"weather": "fog", "temperature": 8.0, "fetched_at": _now - 600.0, "latitude": 30.27, "longitude": -97.74}})
	_same(young.status_text(), "Austin, Texas, US: 8°C, fog. Updated 10 min ago.", "a report saved ten minutes ago is used the moment the game starts")
	await _settle(young, "the lookup a new session starts over a young report")
	_same(young.report.get("weather"), "snow", "and is replaced when the new one arrives")
	young.free()
	var old := _world_from("age", {"version": 1, "mode": "weather", "asked": true, "place": SAVED_AUSTIN,
		"report": {"weather": "fog", "temperature": 8.0, "fetched_at": _now - 3601.0, "latitude": 30.27, "longitude": -97.74}})
	_check(not old.sky_snapshot().has("weather"), "a report saved over an hour ago is not used when the game starts")
	await _settle(old, "the lookup a new session starts over an old report")
	_check(old.sky_snapshot().get("weather") == "snow", "until a new one arrives")
	old.free()
	return true

func _check_modes_and_the_network() -> bool:
	_server.clear_answers()
	_answer_ip(AUSTIN)
	_answer_search("Berlin", BERLINS)
	_answer_forecast(3.2, 71, 9.4)
	var world := _new_world("modes")
	_begin()
	world.set_city("Berlin, NH")
	world.refresh()
	world.set_hemisphere("south")
	world.set_mode("off")
	world.set_city("Berlin, Germany")
	world.refresh()
	world.set_mode("clock")
	world.set_city("")
	world.refresh()
	await _wait_a_moment()
	_check(_asked().is_empty() and _finished.is_empty() and not world.busy, "nothing is asked of the internet unless real weather is switched on")
	_same(world.next_refresh_seconds(), -1.0, "and no lookup is waiting to happen")

	# Changing your mind in the middle of a lookup stops it.
	world.set_mode("weather")
	world.set_mode("off")
	_check(not world.busy and world.next_refresh_seconds() == -1.0, "switching the real sky off stops a lookup that is under way")
	await _wait_a_moment()
	_check(_finished.is_empty() and world.report.is_empty(), "and it never delivers a weather report")
	_same(world.sky_snapshot(), {"real": false}, "the colony is back on its own clock")

	world.set_mode("weather")
	await _settle(world, "a lookup after switching real weather back on")
	_check(world.sky_snapshot().get("weather") == "snow" and _due_in(world, RealWorldScript.REFRESH_SECONDS), "switching real weather back on fetches the weather")
	world.set_mode("clock")
	_check(not world.sky_snapshot().has("weather") and world.sky_snapshot().get("real") == true, "going back to the clock alone takes the weather away and keeps the clock")
	_same(world.next_refresh_seconds(), -1.0, "and stops the lookups")
	_begin()
	world.set_mode("weather")
	_check(world.sky_snapshot().get("weather") == "snow", "switching back within the hour shows the last report at once")
	await _settle(world, "a lookup after switching back to real weather")
	_same(_asked(), [_forecast_request("30.27", "-97.74")], "and fetches a new one without asking again where the computer is")
	world.free()
	return true

func _check_what_was_sent() -> bool:
	# All that leaves the computer is a position to two decimal places (about
	# a kilometre), a typed city name, or a request to place this computer.
	var rough := RegEx.create_from_string("^/v1/forecast\\?latitude=-?\\d{1,2}\\.\\d{2}&longitude=-?\\d{1,3}\\.\\d{2}&current=temperature_2m,weather_code,wind_speed_10m$")
	var weather_requests := 0
	for target in _server.requests:
		if target.begins_with(FORECAST_PATH):
			weather_requests += 1
			_check(rough.search(target) != null, "a weather request carries a rough position and nothing else: %s" % target)
		else:
			_check(target == IP_REQUEST or target.begins_with(SEARCH_PATH + "?name="), "nothing else is asked of the internet: %s" % target)
	_check(weather_requests >= 20, "the weather requests of this whole run were looked at")
	return true

# -----------------------------------------------------------------------------
# Worlds to test, and the pretend weather service they talk to
# -----------------------------------------------------------------------------

## A link to the real world with its own settings file, a clock this test
## sets, and the pretend weather service in place of the internet.
func _new_world(file: String, keep_file: bool = false) -> RealWorldScript:
	var path := _settings_path(file)
	if not keep_file and FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	var world: RealWorldScript = RealWorldScript.new()
	world.settings_path = path
	world.clock_override = func() -> float: return _now
	world.utc_offset_override = int(SIX_HOURS_WEST * 3600.0)
	_point_at(world, _server.address())
	world.refresh_finished.connect(func(got_report: bool) -> void: _finished.append(got_report))
	root.add_child(world)
	return world

## A world that starts from a settings file with this text in it.
func _world_from_text(file: String, text: String) -> RealWorldScript:
	var saved := FileAccess.open(_settings_path(file), FileAccess.WRITE)
	saved.store_string(text)
	saved.close()
	return _new_world(file, true)

func _world_from(file: String, settings: Dictionary) -> RealWorldScript:
	return _world_from_text(file, JSON.stringify(settings))

func _settings_path(file: String) -> String:
	var path := "user://real_world_test_%s.json" % file
	if not path in _files:
		_files.append(path)
	return path

func _point_at(world: RealWorldScript, address: String) -> void:
	world.ip_lookup_url = address + IP_PATH
	world.geocoding_url = address + SEARCH_PATH
	world.forecast_url = address + FORECAST_PATH

func _set_clock(world: RealWorldScript, greenwich_time: String, hours_from_greenwich: float) -> void:
	_now = float(Time.get_unix_time_from_datetime_string(greenwich_time))
	world.utc_offset_override = int(hours_from_greenwich * 3600.0)

func _is_untouched(world: RealWorldScript) -> bool:
	return world.mode == "clock" and not world.asked and world.city == "" and world.hemisphere == "auto" and world.place.is_empty() and world.report.is_empty()

func _date_and_hour(world: RealWorldScript) -> Array:
	var sky := world.sky_snapshot()
	return [sky["year"], sky["month"], sky["day"], sky["hour"]]

func _same_minute(sky: Dictionary, clock: Dictionary) -> bool:
	for part: String in ["year", "month", "day", "hour", "minute"]:
		if int(sky[part]) != int(clock[part]):
			return false
	return true

func _picking(town: String, typed: String, wanted: String) -> String:
	var asked_for := "\"%s\"" % town if typed == "" else "\"%s, %s\"" % [town, typed]
	return "%s finds %s" % [asked_for, "nothing" if wanted == "" else wanted]

## True when the next lookup is due about this many seconds from now.
func _due_in(world: RealWorldScript, seconds: float) -> bool:
	var left := world.next_refresh_seconds()
	return left > 0.0 and left <= seconds and left > seconds - 5.0

## Starts a new count of what the pretend service is asked and how lookups end.
func _begin() -> void:
	_mark = _server.requests.size()
	_finished.clear()

## What the pretend service has been asked since _begin().
func _asked() -> Array:
	return _server.requests.slice(_mark)

## Lets a lookup run to its end. One started as a world loads begins a frame later.
func _settle(world: RealWorldScript, what: String) -> void:
	await process_frame
	await process_frame
	var deadline := Time.get_ticks_msec() + SETTLE_MSEC
	while world.busy and Time.get_ticks_msec() < deadline:
		await process_frame
	_check(not world.busy, "%s comes to an end" % what)

## Lets the game run for a moment: long enough for a request to come back.
func _wait_a_moment() -> void:
	var until := Time.get_ticks_msec() + MOMENT_MSEC
	while Time.get_ticks_msec() < until:
		await process_frame

## Waits for something to become true, for a few seconds at most.
func _wait_until(done: Callable) -> void:
	var deadline := Time.get_ticks_msec() + SETTLE_MSEC
	while not done.call() and Time.get_ticks_msec() < deadline:
		await process_frame

## Runs one more lookup and waits for it.
func _lookup(world: RealWorldScript, what: String) -> void:
	_begin()
	world.refresh()
	await _settle(world, what)

func _answer_ip(place: Dictionary) -> void:
	_server.answer(IP_PATH, 200, JSON.stringify(place))

## Sets the places the service lists for names that start with `town`.
func _answer_search(town: String, places: Array) -> void:
	_server.answer("%s?name=%s" % [SEARCH_PATH, town], 200, JSON.stringify({"results": places, "generationtime_ms": 0.6}))

func _answer_forecast(temperature: float, code: int, wind: float) -> void:
	_server.answer(FORECAST_PATH, 200, _forecast(temperature, code, wind))

## A weather report in the shape the weather service documents.
func _forecast(temperature: float, code: int, wind: float) -> String:
	return JSON.stringify({
		"latitude": 30.25, "longitude": -97.75, "generationtime_ms": 0.05, "utc_offset_seconds": 0,
		"timezone": "GMT", "timezone_abbreviation": "GMT", "elevation": 160.0,
		"current_units": {"time": "iso8601", "interval": "seconds", "temperature_2m": "°C", "weather_code": "wmo code", "wind_speed_10m": "km/h"},
		"current": {"time": "2026-12-22T02:30", "interval": 900, "temperature_2m": temperature, "weather_code": code, "wind_speed_10m": wind},
	})

func _forecast_request(latitude: String, longitude: String) -> String:
	return "%s?latitude=%s&longitude=%s&current=temperature_2m,weather_code,wind_speed_10m" % [FORECAST_PATH, latitude, longitude]

## An address on this computer where nothing is listening.
func _closed_address() -> String:
	var probe := TCPServer.new()
	probe.listen(0, "127.0.0.1")
	var port := probe.get_local_port()
	probe.stop()
	return "http://127.0.0.1:%d" % port

func _tidy() -> void:
	_server.stop()
	for path in _files:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
