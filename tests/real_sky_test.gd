extends SceneTree
## Checks how a colony lives under the real sky: the clock, the season and the
## weather overhead come from the real world, while colonists keep their own
## quick days. Rules that change under the real sky are checked with fixed dice
## rolls. The game's own screens are checked against a pretend weather service
## that runs inside this test, so nothing here uses the internet.
##
##   godot --headless --path . --script tests/real_sky_test.gd

const RealWorldScript := preload("res://autoload/real_world.gd")
const StubWebServer := preload("res://tests/stub_web_server.gd")

const SEED := 7
const IP_PATH := "/ip/"
const SEARCH_PATH := "/v1/search"
const FORECAST_PATH := "/v1/forecast"
## Half past two at night in Greenwich on 22 December 2026. Six hours to the
## west, where this test puts the computer, it is half past eight the evening
## before.
const WINTER_NIGHT := "2026-12-22T02:30:00"
const SIX_HOURS_WEST := -6.0
const SETTLE_MSEC := 8000
const WATCHDOG_SECONDS := 120.0
const SETTINGS_PATH := "user://real_sky_test_settings.json"
const SEED_SEARCH_LIMIT := 400000
const DAY := 1440.0
const HOUR := 60.0
## Far enough from the hearth that no other fire can leap to a building.
const FAR_FROM_HEARTH := 9.0
## The colony's long-standing dice, as the simulation rolls them.
const HEARTH_SPARK_CHANCE := 0.00032
const HEATWAVE_SPARKS := 2.5
const WET_SPARKS := 0.35
const WOLF_GATE := 0.24
const WOLF_NIGHT_CHANCE := 0.16
const WOLF_WINTER_SURGE := 1.6
const FAIR_CROP_GAIN := 0.48

## What the address service says for a computer in Austin.
const AUSTIN := {"success": true, "city": "Austin", "region": "Texas", "country_code": "US", "latitude": 30.267153, "longitude": -97.743057}
## What the city search says for Sydney.
const SYDNEY_FOUND := {"name": "Sydney", "latitude": -33.86785, "longitude": 151.20732, "country_code": "AU", "country": "Australia", "admin1": "New South Wales"}


## Stands in for the real world: the colony reads whatever this holds.
class FakeSky extends RefCounted:
	var snap: Dictionary = {"real": false}

	func sky_snapshot() -> Dictionary:
		return snap


## A sky that answers, but not with the time.
class MumblingSky extends RefCounted:
	func sky_snapshot() -> String:
		return "half past something"


## A colony that only notes where it would save, so the test never writes over
## the autosave of whoever runs it.
class NotingColony extends ColonySim:
	var saved_to: Array = []

	func save_game(path: String = SAVE_PATH) -> bool:
		saved_to.append(path)
		return true


var _failures: int = 0
var _server: StubWebServer
## An address on this computer where nothing is listening.
var _dead_address: String = ""
## The time the game believes it is, in Unix seconds.
var _now: float = 0.0
## The game's own link to the real world.
var _world: RealWorldScript
var _sims: Array[ColonySim] = []


func _initialize() -> void:
	_server = StubWebServer.new()
	_server.start()
	_dead_address = _closed_address()
	_now = float(Time.get_unix_time_from_datetime_string(WINTER_NIGHT))
	# The game's own link to the real world loads with the project. Keep it away
	# from the player's settings, pin its clock, and send its lookups to the
	# pretend weather service.
	if FileAccess.file_exists(SETTINGS_PATH):
		DirAccess.remove_absolute(SETTINGS_PATH)
	_world = root.get_node_or_null("RealWorld") as RealWorldScript
	if _world != null:
		_world.settings_path = SETTINGS_PATH
		_point_at(_server.address())
		_world.clock_override = func() -> float: return _now
		_world.utc_offset_override = int(SIX_HOURS_WEST * 3600.0)
	# A lookup that never ends must fail the run, not hang it.
	create_timer(WATCHDOG_SECONDS).timeout.connect(_give_up)
	call_deferred("_run")


func _check(ok: bool, what: String) -> void:
	if not ok:
		_failures += 1
		print("REAL_SKY_FAIL ", what)


## Like _check for two values that should match. Says what came instead.
func _same(got: Variant, wanted: Variant, what: String) -> void:
	var ok := false
	if (got is int or got is float) and (wanted is int or wanted is float):
		ok = is_equal_approx(float(got), float(wanted))
	else:
		ok = typeof(got) == typeof(wanted) and got == wanted
	if not ok:
		_failures += 1
		print("REAL_SKY_FAIL ", what, ": got ", got, ", wanted ", wanted)


func _give_up() -> void:
	print("REAL_SKY_FAILED the run did not finish in %d seconds" % int(WATCHDOG_SECONDS))
	quit(1)


func _run() -> void:
	root.add_child(_server)
	_check(_server.port > 0, "the pretend weather service is listening")
	_check(_world != null, "the game's link to the real world is loaded")

	for part: Callable in [
		_check_own_sky_untouched, _check_two_clocks, _check_odd_skies, _check_switching_skies, _check_bedtime_and_talk,
		_check_live_weather, _check_paused_colony, _check_saving_and_loading, _check_crops,
		_check_daily_events, _check_morning_routine, _check_kitchen_fires, _check_wolves, _check_night_owls, _check_the_game,
	]:
		# A part that crashes gives nothing back, and its later checks never run.
		var finished: Variant = await part.call()
		_check(finished == true, "%s runs to its end" % part.get_method())

	_tidy()
	if _failures == 0:
		print("REAL_SKY_OK")
	else:
		print("REAL_SKY_FAILED ", _failures)
	quit(1 if _failures > 0 else 0)


# -----------------------------------------------------------------------------
# The colony's own sky
# -----------------------------------------------------------------------------

func _check_own_sky_untouched() -> bool:
	# A colony with no link to the real world, and one whose link is switched
	# off, must live the same day down to the last number.
	var plain := _colony()
	var off := _colony(FakeSky.new())
	for sim: ColonySim in [plain, off]:
		sim.stats["started"] = 0
		sim.set_speed(4)
		for step in range(300):
			sim._process(0.2)
	_check(plain.absolute_day >= 2, "a day goes by in 300 quick steps")
	_check(plain.serialize_state() == off.serialize_state(), "a colony whose real sky is switched off lives exactly like one without it")
	_check(not off.sky_real, "a switched-off sky is not a real sky")
	_same(off.time_string(), off.colony_time_string(), "with the real sky off the sky keeps the colony's time")
	_check(off.date_string().begins_with("Spring · Day "), "with the real sky off the date counts the colony's days")
	return true


# -----------------------------------------------------------------------------
# Two clocks: the real sky and the colony's quick day
# -----------------------------------------------------------------------------

func _check_two_clocks() -> bool:
	var sim := _colony(_sky(23, 12, 3))
	_check(sim.sky_real, "a colony under a real sky knows it")
	_same(sim.time_string(), "23:30", "the sky shows the real time")
	_same(sim.colony_time_string(), "07:00", "the colony starts its own day at seven")
	_same(sim.season_index, 3, "the season is the real one")
	_same(sim.date_string(), "Winter · Dec 21", "the date is the real one")
	_same(sim.day_phase(), "Night", "a real night is night")
	_check(sim.is_night() and not sim.is_colony_night(), "it can be night outside during the colony's morning")
	sim._log("A quiet word for the log.")
	_same(str(sim.event_log.back()["clock"]), "07:00", "the colony's log is kept by the colony's clock")

	sim.set_speed(4)
	for step in range(155):
		sim._process(0.2)
	_same(sim.colony_hour, 19, "the colony's clock runs at the game's quick pace")
	_same(sim.time_string(), "23:30", "the sky stays on the real time while the colony's day goes by")
	_same(sim.date_string(), "Winter · Dec 21", "the colony's quick days do not move the real date")

	# A colony picks its opening weather from the real season's weather.
	var snowy := 0
	for seed_value in range(1, 7):
		var winter := _colony(_sky(23, 12, 3), seed_value)
		var spring := _colony(null, seed_value)
		_check(winter.weather in HFDefs.WEATHER_BY_SEASON[3], "colony %d opens with winter weather under a real winter" % seed_value)
		_check(spring.weather in HFDefs.WEATHER_BY_SEASON[0], "colony %d opens with spring weather on its own" % seed_value)
		if winter.weather == "snow":
			snowy += 1
	_check(snowy > 0, "some colonies open in the snow under a real winter")

	# The real season is as cold as the colony's own would be.
	var own := _colony()
	own.time_min = 26.0 * DAY + 13.0 * HOUR + 30.0
	own.weather = "overcast"
	own._sync_calendar()
	var real := _colony(_sky(13, 12, 3))
	real.weather = "overcast"
	real._sync_calendar()
	_same(own.season_index, 3, "the colony's own 27th day is in winter")
	_same(real.temperature, own.temperature, "a real winter afternoon is as cold as one of the colony's own")
	return true


func _check_odd_skies() -> bool:
	var sky := FakeSky.new()
	var sim := _colony(sky)
	sky.snap = {"real": true, "hour": 99, "minute": -5, "season": 7, "month": 14, "day": 0}
	sim._sync_calendar()
	_same(sim.hour, 23, "an hour past the end of the day is held at 23")
	_same(sim.minute, 0, "a minute below zero is held at 0")
	_same(sim.season_index, 3, "a season that does not exist is held at winter")
	_same(sim.sky_month, 12, "a month past December is held at December")
	_same(sim.sky_day_of_month, 1, "a day below the first is held at the first")

	sky.snap = {}
	sim._sync_calendar()
	_check(not sim.sky_real and sim.hour == sim.colony_hour, "a sky with nothing to say leaves the colony on its own clock")

	# Each odd link takes over from a working one, so an old answer left standing would show.
	sky.snap = _real_sky(20, 12, 3)
	for odd: Array in [
		[RefCounted.new(), "a link that cannot tell the time is ignored"],
		[MumblingSky.new(), "a link that answers with something else is ignored"],
	]:
		sim.sky_source = sky
		sim._sync_calendar()
		_same(sim.hour, 20, "the working link is back in charge")
		sim.sky_source = odd[0]
		sim._sync_calendar()
		_check(not sim.sky_real and sim.hour == sim.colony_hour, odd[1])
	sim.sky_source = sky
	sim._sync_calendar()
	var gone := Node.new()
	sim.sky_source = gone
	gone.free()
	sim._sync_calendar()
	_check(not sim.sky_real and sim.hour == sim.colony_hour, "a link that is gone is ignored")
	sim.sky_source = null
	return true


# -----------------------------------------------------------------------------
# Weather that does not suit the new sky goes, weather that does stays
# -----------------------------------------------------------------------------

func _check_switching_skies() -> bool:
	# The colony's own season is spring. The real one is winter, with no weather report.
	var own := {"real": false}
	var real := _real_sky(12, 12, 3)
	var sky := FakeSky.new()
	var sim := _colony(sky)
	for change: Array in [
		[own, real, "rain", 0.0, "spring rain is on its way out once the real winter takes over"],
		[real, own, "snow", 0.0, "real snow is on its way out once the colony's own spring is back"],
		[own, real, "overcast", 300.0, "clouds that suit both seasons stay when the real winter takes over"],
		[real, own, "overcast", 300.0, "clouds that suit both seasons stay when the colony's own spring is back"],
	]:
		sky.snap = change[0]
		sim._sync_calendar()
		sim.weather = change[2]
		sim.weather_timer = 300.0
		sky.snap = change[1]
		sim._sync_calendar()
		_same(sim.weather_timer, change[3], change[4])
	return true


# -----------------------------------------------------------------------------
# Bedtime and talk follow the colony's clock
# -----------------------------------------------------------------------------

func _check_bedtime_and_talk() -> bool:
	# Real noon, late evening for the colony.
	var late := _colony(_sky(12, 6, 1))
	late.time_min = 23.0 * HOUR
	late._sync_calendar()
	_everyone_idle(late)
	var sleeper := _rested(late, 0)
	late._choose_action(sleeper)
	_same(str(sleeper["action_data"].get("type", "")), "sleep", "colonists go to bed by the colony's clock, even at real noon")
	_everyone_idle(late)
	_check(not late._start_social(_rested(late, 1)), "nobody starts a chat during the colony's night, even at real noon")
	late.time_min = 5.0 * HOUR
	late._sync_calendar()
	_same(late._sleep_minutes_remaining(), 180.0, "a colonist asleep at five by the colony's clock wakes at seven, whatever the real time")
	late.time_min = 21.75 * HOUR
	late._sync_calendar()
	_same(late._sleep_minutes_remaining(), 555.0, "bedtime at 21:45 by the colony's clock leads to its seven in the morning")
	late.time_min = 2.25 * HOUR
	late._sync_calendar()
	_same(late._sleep_minutes_remaining(), 285.0, "bedtime at 02:15 by the colony's clock leads to its seven in the morning")

	# Half past five on a real winter night, noon for the colony.
	var early := _colony(_sky(5, 12, 3))
	early.time_min = 12.0 * HOUR
	early._sync_calendar()
	_everyone_idle(early)
	var worker := _rested(early, 0)
	early._choose_action(worker)
	_check(str(worker["action_data"].get("type", "")) != "sleep", "a real night does not send colonists to bed at the colony's noon")
	_everyone_idle(early)
	_check(early._start_social(_rested(early, 1)), "colonists chat during the colony's day, even on a real night")
	_everyone_idle(early)
	var talker := _rested(early, 2)
	talker["social_cooldown"] = 0.0
	early.rng.seed = _seed_rolling(0.0, 0.32)
	early._idle_behavior(talker)
	_same(str(talker["action_data"].get("type", "")), "social", "a colonist with nothing to do looks for a chat at the colony's noon, even on a real night")
	_same(early._sleep_minutes_remaining(), 480.0, "a nap at the colony's noon is not cut short by the real dawn")
	return true


# -----------------------------------------------------------------------------
# Live weather
# -----------------------------------------------------------------------------

func _check_live_weather() -> bool:
	var sky := _sky(13, 12, 3, "overcast", 3.0)
	var sim := _colony(sky)
	_check(sim.sky_live_weather, "a weather report makes the colony's weather live")
	_same(sim.weather, "overcast", "a new colony opens with the reported weather")
	_same(sim.temperature, 3.0, "the colony is as warm as the report says")
	_same(sim.temperature_text(), "3°C", "the reported temperature is shown")
	_same(_logged(sim, "The weather turns to"), 0, "the opening report arrives without fuss")

	sky.snap = _real_sky(13, 12, 3, "rain", 6.0)
	sim._sync_calendar()
	sim._sync_calendar()
	_same(sim.weather, "rain", "a new report changes the weather")
	_same(_logged(sim, "The weather turns to rain."), 1, "a change in the report is told once")

	sky.snap = _real_sky(13, 12, 3, "snow", -30.0)
	sim._sync_calendar()
	_same(_alerted(sim, str(HFDefs.WEATHER["snow"]["name"])), 1, "reported snow raises the snow alert")
	_same(sim.temperature, ColonySim.LIVE_TEMP_MIN, "a bitter report is kept survivable for the colony")
	_same(sim.temperature_text(), "-30°C", "the true cold is still shown")
	sky.snap = _real_sky(13, 6, 1, "heatwave", 45.0)
	sim._sync_calendar()
	_same(sim.temperature, ColonySim.LIVE_TEMP_MAX, "a scorching report is kept survivable for the colony")
	_same(sim.temperature_text(), "45°C", "the true heat is still shown")

	# The colony stops rolling its own weather while reports come in.
	sky.snap = _real_sky(13, 12, 3, "overcast", 3.0)
	sim._sync_calendar()
	sim.weather_timer = 0.0
	sim._update_environment(1.0)
	_same(sim.weather, "overcast", "the colony does not roll its own weather over a live report")
	sky.snap = _real_sky(13, 12, 3, "frogs", 3.0)
	sim._sync_calendar()
	_check(not sim.sky_live_weather, "weather the colony does not know is no report")
	_same(sim.weather, "overcast", "unknown weather leaves the weather alone")
	sky.snap = _real_sky(13, 12, 3)
	sim._sync_calendar()
	sim.weather_timer = 0.0
	sim._update_environment(1.0)
	_check(sim.weather != "overcast" and sim.weather in HFDefs.WEATHER_BY_SEASON[3], "without a report the colony rolls the real season's weather again")
	return true


func _check_paused_colony() -> bool:
	var sky := _sky(20, 12, 3, "overcast", 3.0)
	var sim := _colony(sky)
	sim.set_speed(0)
	sky.snap = _real_sky(21, 12, 3, "snow", -4.0)
	sim._process(0.2)
	_same(sim.hour, 21, "a paused colony still sits under a moving sky")
	_same(sim.weather, "snow", "a paused colony still gets the weather report")
	_same(sim.time_min, 420.0, "a paused colony's own clock stands still")
	return true


# -----------------------------------------------------------------------------
# Saving and loading
# -----------------------------------------------------------------------------

func _check_saving_and_loading() -> bool:
	var saved := _colony(_sky(23, 12, 3, "snow", -4.0))
	saved.time_min = 3.0 * DAY + 15.0 * HOUR + 20.0
	saved._sync_calendar()
	var text: String = saved.serialize_state()
	var data: Variant = JSON.parse_string(text)
	_check(data is Dictionary, "a colony under the real sky saves")
	if data is Dictionary:
		for key in data.keys():
			_check(not str(key).begins_with("sky"), "the save keeps nothing of the sky (%s)" % str(key))

	# Loaded months later, on a summer morning.
	var later := ColonySim.new()
	_sims.append(later)
	later.set_process(false)
	later.sky_source = _sky(9, 7, 1, "clear", 24.0)
	_check(later.deserialize_state(text), "the save loads under another sky")
	_same(later.colony_time_string(), "15:20", "the colony's own time of day comes back from the save")
	_same(later.absolute_day, 4, "the colony's own day count comes back from the save")
	_same(later.hour, 9, "the sky after loading is the real one of that moment")
	_same(later.season_index, 1, "the season after loading is the real one of that moment")
	_same(later.weather, "clear", "the weather after loading is the live report, not the saved weather")
	_same(_logged(later, "The weather turns to"), 0, "the first report after loading arrives without fuss")

	# Loaded with the real sky switched off.
	var plain := ColonySim.new()
	_sims.append(plain)
	plain.set_process(false)
	_check(plain.deserialize_state(text), "the save loads with no real sky")
	_same(plain.hour, 15, "with no real sky the sky follows the colony's saved time")
	_same(plain.date_string(), "Spring · Day 4", "with no real sky the date counts the colony's days")
	return true


# -----------------------------------------------------------------------------
# Crops through a real winter
# -----------------------------------------------------------------------------

func _check_crops() -> bool:
	var floor_gain: float = FAIR_CROP_GAIN * ColonySim.REAL_SKY_MIN_CROP_FACTOR
	var kill_seed: int = _seed_for_frost_kill()
	_check(kill_seed > 0, "a roll of the dice that lets a frost kill seedlings is found")

	# The colony's own winter night: frost shrinks a crop and can kill seedlings.
	var own := _colony()
	_no_green_thumbs(own)
	var own_plot: Dictionary = _farm_plot(own, 30.0)
	own.time_min = 26.0 * DAY + 2.0 * HOUR
	own.weather = "snow"
	own._sync_calendar()
	_check(own.temperature < 2.0, "the colony's own winter night freezes")
	own._update_crops()
	var lost: float = 30.0 - float(own_plot["growth"])
	_check(lost >= 0.15 and lost <= 0.55, "under the colony's own sky a frost shrinks the crop (it lost %.2f)" % lost)
	own_plot["growth"] = 0.1
	own.rng.seed = kill_seed
	own._update_crops()
	_check(not bool(own_plot["planted"]), "under the colony's own sky a frost can kill seedlings")
	_same(_logged(own, "Frost kills the seedlings in a farm plot."), 1, "the colony hears about its dead seedlings")

	# The same night under the real sky: a frozen field grows on, slowly.
	var real := _colony(_sky(2, 12, 3))
	_no_green_thumbs(real)
	var real_plot: Dictionary = _farm_plot(real, 30.0)
	real.weather = "snow"
	real._sync_calendar()
	_check(real.temperature < 2.0, "the real winter night freezes too")
	real._update_crops()
	_same(float(real_plot["growth"]), 30.0 + floor_gain, "under the real sky a frozen field grows at half a fair day's pace")
	real_plot["growth"] = 0.1
	real.rng.seed = kill_seed
	real._update_crops()
	_check(bool(real_plot["planted"]), "under the real sky a frost does not kill seedlings")
	_same(float(real_plot["growth"]), 0.1 + floor_gain, "under the real sky seedlings grow through the frost")
	_same(_logged(real, "Frost kills"), 0, "under the real sky nobody hears of dead seedlings")

	# A green thumb still counts on top of the slow pace.
	var farmer: Dictionary = real.colonists[0]
	farmer["traits"].append("green_thumb")
	farmer["priorities"]["farm"] = 3
	real_plot["growth"] = 30.0
	real._update_crops()
	_same(float(real_plot["growth"]), 30.0 + floor_gain * 1.08, "a green thumb speeds the slow winter field as well")

	# A live report of snow, then of a mild grey day: both sit under the floor.
	var live_sky := _sky(2, 12, 3, "snow", -5.0)
	var live := _colony(live_sky)
	_no_green_thumbs(live)
	var live_plot: Dictionary = _farm_plot(live, 30.0)
	live._sync_calendar()
	live._update_crops()
	_same(float(live_plot["growth"]), 30.0 + floor_gain, "a live report of snow leaves the field at the slow pace")
	live_sky.snap = _real_sky(13, 12, 3, "overcast", 4.0)
	live._sync_calendar()
	live_plot["growth"] = 30.0
	live._update_crops()
	_same(float(live_plot["growth"]), 30.0 + floor_gain, "a live report of a mild grey day is lifted to the slow pace")
	var grey_gain: float = FAIR_CROP_GAIN * ((4.0 + 7.0) / 25.0) * float(HFDefs.WEATHER["overcast"]["crop"])
	own_plot["planted"] = true
	own_plot["growth"] = 30.0
	own.weather = "overcast"
	own._sync_calendar()
	own.temperature = 4.0
	own._update_crops()
	_same(float(own_plot["growth"]), 30.0 + grey_gain, "the same grey day under the colony's own sky grows crops at its own pace")
	_check(grey_gain < floor_gain, "and that pace is slower than the real sky's floor")

	# A fair summer day grows crops just the same under either sky.
	var fair_gain: float = FAIR_CROP_GAIN * (24.0 + 7.0) / 25.0
	own_plot["growth"] = 30.0
	own.weather = "clear"
	own._sync_calendar()
	own.temperature = 24.0
	own._update_crops()
	_same(float(own_plot["growth"]), 30.0 + fair_gain, "a fair day under the colony's own sky grows crops at the full pace")
	live_sky.snap = _real_sky(13, 6, 1, "clear", 24.0)
	live._sync_calendar()
	live_plot["growth"] = 30.0
	live._update_crops()
	_same(float(live_plot["growth"]), 30.0 + fair_gain, "a fair day under the real sky grows crops at the same full pace")
	return true


# -----------------------------------------------------------------------------
# Daily events that are really weather
# -----------------------------------------------------------------------------

func _check_daily_events() -> bool:
	var snap_seed: int = _seed_rolling(0.08, 0.12)
	var warm_seed: int = _seed_rolling(0.345, 0.375)
	_check(snap_seed > 0 and warm_seed > 0, "rolls of the dice for a cold snap and for warm days are found")

	# A cold snap is the colony's own weather. It stays until a live report rules.
	for sim: ColonySim in [_colony(), _colony(_sky(13, 12, 3))]:
		var whose: String = "the real clock alone" if sim.sky_real else "the colony's own sky"
		sim.rng.seed = snap_seed
		sim._roll_daily_event()
		_same(sim.temp_modifier, -8.0, "a cold snap chills the colony under %s" % whose)
		_same(sim.temp_modifier_until, sim.time_min + 720.0, "the cold snap lasts half a day under %s" % whose)
		_same(_logged(sim, "A cold snap settles over the clearing."), 1, "the cold snap is told under %s" % whose)
		_same(_alerted(sim, "Cold snap"), 1, "the cold snap raises an alert under %s" % whose)
	var live := _colony(_sky(13, 12, 3, "overcast", 3.0))
	live.rng.seed = snap_seed
	live._roll_daily_event()
	_same(live.temp_modifier, 0.0, "a live weather report leaves no room for a made-up cold snap")
	_same(_logged(live, "A cold snap settles"), 0, "no cold snap is told under a live report")
	_same(_alerted(live, "Cold snap"), 0, "no cold snap alert is raised under a live report")

	# Warm days and gentle rain are weather too.
	var own := _colony()
	var own_plot: Dictionary = _farm_plot(own, 30.0)
	own.rng.seed = warm_seed
	own._roll_daily_event()
	_same(float(own_plot["growth"]), 48.0, "warm days push the colony's own crops along")
	_same(_logged(own, "Warm days and gentle rain push the crops along."), 1, "the warm days are told")
	var live_plot: Dictionary = _farm_plot(live, 30.0)
	live.rng.seed = warm_seed
	live._roll_daily_event()
	_same(float(live_plot["growth"]), 30.0, "under a live report no made-up warm days push the crops")
	_same(_logged(live, "Warm days"), 0, "no warm days are told under a live report")
	return true


# -----------------------------------------------------------------------------
# The day's event and the autosave follow the colony's clock
# -----------------------------------------------------------------------------

func _check_morning_routine() -> bool:
	# Five in the morning of the colony's second day, at real noon.
	var early := _noting_colony(_sky(12, 6, 1), DAY + 5.0 * HOUR)
	early._update_environment(0.0)
	early._autosave_check()
	_same(early.last_daily_event_day, 0, "the day's event waits for the colony's morning, even at real noon")
	_same(early.saved_to, [], "the autosave waits for the colony's morning, even at real noon")

	# Nine in the morning of the colony's second day, on a real night.
	var late := _noting_colony(_sky(2, 12, 3), DAY + 9.0 * HOUR)
	late._update_environment(0.0)
	late._autosave_check()
	_same(late.last_daily_event_day, 2, "the day's event comes in the colony's morning, even on a real night")
	_same(late.saved_to, [ColonySim.AUTOSAVE_PATH], "the autosave comes in the colony's morning, even on a real night")
	return true


# -----------------------------------------------------------------------------
# Kitchen fires in a real dry spell
# -----------------------------------------------------------------------------

func _check_kitchen_fires() -> bool:
	var share: float = ColonySim.REAL_SKY_FIRE_SHARE
	var quiet_seed: int = _seed_rolling(0.4, 0.6)
	var own_only_seed: int = _seed_rolling(HEARTH_SPARK_CHANCE * share * 1.05, HEARTH_SPARK_CHANCE * 0.95)
	var both_seed: int = _seed_rolling(0.0, HEARTH_SPARK_CHANCE * share * 0.9)
	var heat_seed: int = _seed_rolling(HEARTH_SPARK_CHANCE * HEATWAVE_SPARKS * share * 1.05, HEARTH_SPARK_CHANCE * HEATWAVE_SPARKS * 0.95)
	var wet_seed: int = _seed_rolling(HEARTH_SPARK_CHANCE * WET_SPARKS * share * 1.05, HEARTH_SPARK_CHANCE * WET_SPARKS * 0.95)
	_check(quiet_seed > 0 and own_only_seed > 0 and both_seed > 0 and heat_seed > 0 and wet_seed > 0, "rolls of the dice for every kind of spark are found")

	# The colony's own sky keeps its own spark rates.
	var own := _colony()
	var own_kitchen: Dictionary = _kitchen(own)
	own.weather = "clear"
	_check(_catches_fire(own, own_kitchen, own_only_seed), "a dry day under the colony's own sky keeps its full spark rate")
	_check(_catches_fire(own, own_kitchen, both_seed), "a rare spark lights the kitchen under the colony's own sky")
	_check(not _catches_fire(own, own_kitchen, quiet_seed), "an ordinary roll lights nothing")
	own.weather = "heatwave"
	_check(_catches_fire(own, own_kitchen, heat_seed), "the colony's own heatwave makes sparks far more likely")
	own.weather = "rain"
	_check(_catches_fire(own, own_kitchen, wet_seed), "rain under the colony's own sky still lets the rarest spark through")
	_check(not _catches_fire(own, own_kitchen, own_only_seed), "rain under the colony's own sky damps the sparks")

	# A live report of dry weather can last for weeks, so sparks come less often.
	var live_sky := _sky(13, 6, 1, "clear", 24.0)
	var live := _colony(live_sky)
	var live_kitchen: Dictionary = _kitchen(live)
	live._sync_calendar()
	_check(live.sky_live_weather and live.weather == "clear", "the live report says clear")
	_check(not _catches_fire(live, live_kitchen, own_only_seed), "a spark the colony's own dry day would light leaves the kitchen alone under a live dry report")
	_check(_catches_fire(live, live_kitchen, both_seed), "a rare enough spark still lights the kitchen under a live dry report")
	_check(not _catches_fire(live, live_kitchen, quiet_seed), "an ordinary roll lights nothing under a live report")
	live_sky.snap = _real_sky(13, 6, 1, "heatwave", 36.0)
	live._sync_calendar()
	_check(_catches_fire(live, live_kitchen, own_only_seed), "a live heatwave still raises the spark rate")
	_check(not _catches_fire(live, live_kitchen, heat_seed), "but not as far as the colony's own short heatwave")
	live_sky.snap = _real_sky(13, 6, 1, "rain", 15.0)
	live._sync_calendar()
	_check(_catches_fire(live, live_kitchen, wet_seed), "live rain keeps the colony's own wet-weather spark rate")

	# The rule needs a live report: the real clock alone changes nothing here.
	var clock := _colony(_sky(13, 6, 1))
	var clock_kitchen: Dictionary = _kitchen(clock)
	clock.weather = "clear"
	_check(not clock.sky_live_weather, "the real clock alone brings no weather report")
	_check(_catches_fire(clock, clock_kitchen, own_only_seed), "with the real clock alone a dry day keeps the full spark rate")
	return true


# -----------------------------------------------------------------------------
# Wolves and the real night
# -----------------------------------------------------------------------------

func _check_wolves() -> bool:
	var share: float = ColonySim.REAL_NIGHT_WOLF_SHARE
	var own := _colony()
	_add_rabbit(own)
	var everywhere_seed: int = _seed_for_wolf_roll(own, 0.0, WOLF_NIGHT_CHANCE * share * 0.9)
	var own_night_seed: int = _seed_for_wolf_roll(own, WOLF_NIGHT_CHANCE * share * 1.05, WOLF_NIGHT_CHANCE * 0.95)
	var winter_seed: int = _seed_for_wolf_roll(own, WOLF_NIGHT_CHANCE * 1.05, WOLF_NIGHT_CHANCE * WOLF_WINTER_SURGE * 0.95)
	_check(everywhere_seed > 0 and own_night_seed > 0 and winter_seed > 0, "rolls of the dice for every kind of wolf night are found")

	# The colony's own nights: a steady chance, and more of it in winter.
	own.time_min = 4.0 * DAY + 23.0 * HOUR
	own._sync_calendar()
	_check(_wolf_comes(own, everywhere_seed), "a wolf can come on the colony's own spring night")
	_check(_wolf_comes(own, own_night_seed), "the colony's own night keeps its full wolf chance")
	_check(not _wolf_comes(own, winter_seed), "a spring night is not a winter night")
	own.time_min = 26.0 * DAY + 23.0 * HOUR
	own._sync_calendar()
	_check(_wolf_comes(own, winter_seed), "the colony's own winter night brings wolves more often")
	own.time_min = 4.0 * DAY + 12.0 * HOUR
	own._sync_calendar()
	_check(not _wolf_comes(own, everywhere_seed), "no wolf comes by the colony's own daylight")

	# A real night lasts for many colony days, so each check carries a smaller
	# chance, and a real winter adds nothing on top.
	var sky := _sky(23, 12, 3)
	var real := _colony(sky)
	_add_rabbit(real)
	real.time_min = 4.0 * DAY + 12.0 * HOUR
	real._sync_calendar()
	_check(real.is_night() and not real.is_colony_night(), "it is a real night and the colony's own midday")
	_check(_wolf_comes(real, everywhere_seed), "a wolf can come in the real night, whatever the colony's own hour")
	_check(not _wolf_comes(real, own_night_seed), "the real night carries a smaller wolf chance at each check")
	_check(not _wolf_comes(real, winter_seed), "a real winter night adds no wolves on top")
	sky.snap = _real_sky(12, 12, 3)
	real.time_min = 4.0 * DAY + 23.0 * HOUR
	real._sync_calendar()
	_check(not _wolf_comes(real, everywhere_seed), "no wolf comes by real daylight, even at the colony's own midnight")
	sky.snap = _real_sky(23, 12, 3)
	real.time_min = 2.0 * DAY + 12.0 * HOUR
	real._sync_calendar()
	_check(not _wolf_comes(real, everywhere_seed), "the colony's first three days stay free of wolves under the real sky too")
	return true


# -----------------------------------------------------------------------------
# Night owls work by the real night
# -----------------------------------------------------------------------------

func _check_night_owls() -> bool:
	var sky := _sky(23, 12, 3)
	var sim := _colony(sky)
	var owl: Dictionary = sim.colonists[0]
	var lark: Dictionary = sim.colonists[1]
	if not sim.has_trait(owl, "night_owl"):
		owl["traits"].append("night_owl")
	lark["traits"].erase("night_owl")
	var job: Dictionary = {"type": "build", "building_id": -1}

	# A real night at the colony's own midday.
	sim.time_min = 12.0 * HOUR
	sim._sync_calendar()
	sim.weather = "clear"
	var owl_by_night: float = sim._work_speed(owl, job)
	var lark_by_night: float = sim._work_speed(lark, job)

	# A real day at the colony's own late evening.
	sky.snap = _real_sky(12, 12, 3)
	sim.time_min = 23.0 * HOUR
	sim._sync_calendar()
	sim.weather = "clear"
	var owl_by_day: float = sim._work_speed(owl, job)
	var lark_by_day: float = sim._work_speed(lark, job)

	_same(owl_by_night / owl_by_day, float(HFDefs.TRAITS["night_owl"]["night_work"]), "a night owl works faster in the real night, not at the colony's own late hour")
	_same(lark_by_night, lark_by_day, "everyone else works the same by real night and by real day")
	return true


# -----------------------------------------------------------------------------
# The game itself: the top bar, the offer card and the Real Sky screen
# -----------------------------------------------------------------------------

func _check_the_game() -> bool:
	# Loaded here and left untyped: naming the game's screens in this script would
	# load them before the autoloads they need.
	var main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await _frames(2)
	var hud = main.hud

	# From the title screen, before any colony exists. That column has no height to
	# spare at 1280x720, so the new button sits beside an old one.
	var sky_button := _button(hud.title_screen, "REAL SKY")
	var cloud_button := _button(hud.title_screen, "CLOUD SAVES & RANKS")
	_check(sky_button.global_position.y == cloud_button.global_position.y and sky_button.global_position.x > cloud_button.global_position.x,
		"the title screen's Real Sky button shares a row with cloud saves")
	_press(hud.title_screen, "REAL SKY")
	_check(hud.sky_overlay.visible, "the title screen opens the Real Sky screen")
	_same(hud.sky_now_label.text, "The sky right now: Winter · Dec 21 · 20:30", "the Real Sky screen shows this computer's date and time")
	_press(hud.sky_overlay, "CLOSE")
	_check(not hud.sky_overlay.visible and not hud.pause_overlay.visible, "closing it from the title screen does not land in the pause menu")

	# A new colony on a real winter evening.
	main._start_new_colony()
	var sim: ColonySim = main.sim
	sim.set_speed(0)
	sim.auto_save_enabled = false
	await _shown(hud)
	_check(sim.sky_source == _world, "a new colony looks up at the real sky")
	_check(sim.sky_real, "the real sky is on from the start")
	_same([sim.hour, sim.minute, sim.season_index], [20, 30, 3], "the colony's sky has this computer's hour, minute and season")
	_same(hud.date_label.text, "WINTER · DEC 21 · DAY 1", "the top bar shows the real date beside the colony's own day")
	_same(hud.clock_label.text, "20:30 · Night", "the top bar shows the real time of day")
	_same(hud.weather_label.text, "%s · %s" % [sim.temperature_text(), sim.weather_name()], "the top bar shows the colony's weather")
	var tip: String = hud.time_box.tooltip_text
	_check(tip.contains("The sky follows this computer's clock and calendar."), "the clock explains where its time comes from")
	_check(tip.contains("Colonists keep their own quick days: for them it is 07:00 on day 1."), "the clock explains the colony's own quick day")
	_check(not tip.contains(RealWorldScript.OWN_WEATHER_NOTE) and not tip.contains("Weather for"), "with the real clock alone the clock says nothing of real weather")
	_check(hud.sky_offer.visible, "a first colony is offered real weather")

	# The offer is made once and takes no for an answer.
	_press(hud.sky_offer, "NOT NOW")
	await _shown(hud)
	_check(_world.asked and not hud.sky_offer.visible, "\"not now\" puts the offer away")
	_same(_world.mode, RealWorldScript.MODE_CLOCK, "\"not now\" keeps the real clock without real weather")
	var kept: Variant = JSON.parse_string(FileAccess.get_file_as_string(SETTINGS_PATH)) if FileAccess.file_exists(SETTINGS_PATH) else null
	_check(kept is Dictionary and bool(kept.get("asked", false)), "the answer is remembered for the next session")

	_ask_again()
	await _shown(hud)
	_check(hud.sky_offer.visible, "a player who has not answered is offered real weather again")
	_press(hud.sky_offer, "CHOOSE A CITY")
	await _shown(hud)
	_check(_world.asked and hud.sky_overlay.visible and not hud.sky_offer.visible, "\"choose a city\" opens the Real Sky screen and puts the offer away")
	_check(main._modal_open(), "the Real Sky screen holds the game's attention")
	_same(hud.sky_status_label.text, "The sky follows this computer's clock and calendar. Nothing is sent over the internet.", "the Real Sky screen says nothing is sent while only the clock is used")
	_same(hud.sky_hemisphere_button.text, "SEASONS: AUTOMATIC", "seasons start out automatic")

	# Seasons can be turned to the other half of the world.
	hud.sky_hemisphere_button.pressed.emit()
	await _shown(hud)
	_same(hud.sky_hemisphere_button.text, "SEASONS: NORTHERN", "one press picks the northern seasons")
	_same(sim.season_index, 3, "December is winter in the north")
	hud.sky_hemisphere_button.pressed.emit()
	await _shown(hud)
	_same(hud.sky_hemisphere_button.text, "SEASONS: SOUTHERN", "a second press picks the southern seasons")
	_same(hud.sky_now_label.text, "The sky right now: Summer · Dec 21 · 20:30", "the Real Sky screen shows December as summer in the south")
	_same(sim.season_index, 1, "the colony's season turns to summer")
	_same(hud.date_label.text, "SUMMER · DEC 21 · DAY 1", "the top bar turns to summer")
	hud.sky_hemisphere_button.pressed.emit()
	await _shown(hud)
	_same(hud.sky_hemisphere_button.text, "SEASONS: AUTOMATIC", "a third press goes back to automatic")
	_same(sim.season_index, 3, "back on automatic it is winter again")

	# Switched off, the colony goes back to its own calendar and weather.
	hud.sky_mode_buttons["off"].pressed.emit()
	await _shown(hud)
	_check(not sim.sky_real, "switching the real sky off reaches the colony")
	_same(hud.date_label.text, "SPRING · DAY 1 · YEAR 1", "the top bar goes back to the colony's own calendar")
	_same(hud.clock_label.text, "07:00 · Dawn", "the top bar goes back to the colony's own time")
	_same(hud.time_box.tooltip_text, "", "the clock has nothing to explain under the colony's own sky")
	_same(hud.sky_now_label.text, "The sky right now: the colony's own", "the Real Sky screen says the sky is the colony's own")
	_same(hud.sky_status_label.text, "The colony keeps its own clock, seasons and weather.", "the Real Sky screen says the colony keeps its own time")
	_check(hud.sky_hemisphere_button.disabled, "seasons cannot be turned while the real sky is off")
	_check(sim.weather in HFDefs.WEATHER_BY_SEASON[0] or sim.weather_timer == 0.0, "weather that does not belong to the colony's own spring is on its way out")
	hud.sky_mode_buttons["clock"].pressed.emit()
	await _shown(hud)
	_check(sim.sky_real and sim.season_index == 3, "switching the real clock back on brings the real winter back")
	_check(_server.requests.is_empty(), "none of this sends anything over the internet")

	# Asking for real weather with no internet.
	_point_at(_dead_address)
	_press(hud.sky_overlay, "CLOSE")
	_ask_again()
	await _shown(hud)
	_press(hud.sky_offer, "USE REAL WEATHER")
	_same(_world.mode, RealWorldScript.MODE_WEATHER, "\"use real weather\" switches real weather on")
	_check(_toast_shown(hud, "Looking up the weather where you are."), "the player is told a lookup has started")
	await _settle("a lookup with no internet")
	await _shown(hud)
	_check(not hud.sky_offer.visible, "the offer is put away once it is answered")
	_same(_world.last_error, "No internet right now.", "the lookup reports that there is no internet")
	_same(_world.status_text(), "No internet right now. The colony is using its own weather for now.", "the status says the colony is on its own weather")
	_check(sim.sky_real and not sim.sky_live_weather, "the colony keeps the real clock and its own weather")
	_check(str(hud.time_box.tooltip_text).contains(RealWorldScript.OWN_WEATHER_NOTE), "the clock says the colony is on its own weather for now")
	_check(_world.next_refresh_seconds() > 0.0, "another try is on its way")

	# The internet comes back, and the player asks again from the pause menu.
	_point_at(_server.address())
	_answer_ip(AUSTIN)
	_answer_forecast(3.0, 3, 10.0)
	hud._open_pause()
	_press(hud.pause_overlay, "REAL SKY")
	_check(hud.sky_overlay.visible, "the pause menu opens the Real Sky screen")
	var before: int = _server.requests.size()
	_press(hud.sky_overlay, "USE MY LOCATION")
	await _settle("a lookup by this computer's location")
	await _shown(hud)
	var asked: Array = _server.requests.slice(before)
	_same(asked.size(), 2, "a lookup by location asks the internet two things")
	_check(asked.size() == 2 and str(asked[0]).begins_with(IP_PATH) and str(asked[1]).begins_with(FORECAST_PATH), "first where this computer is, then the weather there")
	_same(_world.place_name(), "Austin, Texas, US", "the place is named")
	_same(_world.status_text(), "Austin, Texas, US: 3°C, overcast. Updated just now.", "the status gives the place and its weather")
	_same(hud.sky_status_label.text, _world.status_text(), "the Real Sky screen shows that status")
	_same(sim.weather, "overcast", "the colony gets the real weather")
	_same(sim.temperature, 3.0, "the colony gets the real temperature")
	_same(hud.weather_label.text, "3°C · Overcast", "the top bar shows the real weather")
	_check(str(hud.time_box.tooltip_text).contains("Weather for Austin, Texas, US. Weather data by Open-Meteo.com"), "the clock names the place and credits the weather service")
	_press(hud.sky_overlay, "CLOSE")
	_check(not hud.sky_overlay.visible and hud.pause_overlay.visible, "closing the Real Sky screen goes back to the pause menu")
	hud._refresh_game()
	var pause_date := hud.pause_overlay.find_child("PauseDate", true, false) as Label
	_check(pause_date != null, "the pause menu has its date line")
	if pause_date != null:
		_same(pause_date.text, "Winter · Dec 21 · 20:30 · 3°C · Overcast · Colony day 1, 07:00", "the pause menu shows the real date and weather beside the colony's own day")
	hud._resume_game()
	sim.set_speed(0)

	# A city typed in by hand: no location lookup, and that city's seasons.
	_answer_search("Sydney", [SYDNEY_FOUND])
	_answer_forecast(24.0, 0, 12.0)
	hud._open_pause()
	_press(hud.pause_overlay, "REAL SKY")
	hud.sky_city_edit.text = "Sydney"
	before = _server.requests.size()
	_press(hud.sky_overlay, "USE THIS CITY")
	await _settle("a lookup by a typed city")
	await _shown(hud)
	asked = _server.requests.slice(before)
	_check(not asked.is_empty() and str(asked[0]).begins_with(SEARCH_PATH), "a typed city is looked up by name first")
	_check(asked.all(func(target: String) -> bool: return not target.begins_with(IP_PATH)), "a typed city needs no lookup of where this computer is")
	_same(_world.place_name(), "Sydney, New South Wales, AU", "the typed city is found and named")
	_same(_world.status_text(), "Sydney, New South Wales, AU: 24°C, clear. Updated just now.", "the status gives the city and its weather")
	_same([sim.season_index, sim.hour], [1, 20], "the colony takes the city's summer and keeps this computer's hour")
	_same(sim.weather, "clear", "the colony gets the city's weather")
	_same(hud.date_label.text, "SUMMER · DEC 21 · DAY 1", "the top bar shows the city's season on this computer's date")
	_same(hud.weather_label.text, "24°C · Clear", "the top bar shows the city's weather")

	_world.set_mode(RealWorldScript.MODE_CLOCK)
	main.queue_free()
	await _frames(2)
	return true


# -----------------------------------------------------------------------------
# Colonies and skies
# -----------------------------------------------------------------------------

## A new colony under the given sky, or under the game's own when there is none.
func _colony(sky: Object = null, seed_value: int = SEED) -> ColonySim:
	var sim := ColonySim.new()
	_open_colony(sim, sky, seed_value)
	return sim

func _open_colony(sim: ColonySim, sky: Object, seed_value: int) -> void:
	sim.sky_source = sky
	sim.new_colony(seed_value)
	sim.set_process(false)
	sim.auto_save_enabled = false
	_sims.append(sim)

## A colony at the given minute of its life, played long enough to be worth an autosave.
func _noting_colony(sky: Object, at_minute: float) -> NotingColony:
	var sim := NotingColony.new()
	_open_colony(sim, sky, SEED)
	sim.auto_save_enabled = true
	sim.game_elapsed_seconds = 60.0
	sim.time_min = at_minute
	sim._sync_calendar()
	return sim

## What the real sky reports on the 21st of a month at half past an hour. Without
## a weather it is the clock and calendar alone.
func _real_sky(hour: int, month: int, season: int, weather: String = "", temperature: float = 0.0) -> Dictionary:
	var snap := {
		"real": true, "year": 2026, "month": month, "day": 21, "hour": hour, "minute": 30, "second": 0,
		"season": season, "place": "Testville",
	}
	if weather != "":
		snap["weather"] = weather
		snap["temperature"] = temperature
	return snap

func _sky(hour: int, month: int, season: int, weather: String = "", temperature: float = 0.0) -> FakeSky:
	var sky := FakeSky.new()
	sky.snap = _real_sky(hour, month, season, weather, temperature)
	return sky

## How many lines of the colony's log begin with these words.
func _logged(sim: ColonySim, words: String) -> int:
	var count := 0
	for entry: Dictionary in sim.event_log:
		if str(entry.get("text", "")).begins_with(words):
			count += 1
	return count

func _alerted(sim: ColonySim, title: String) -> int:
	var count := 0
	for alert: Dictionary in sim.alerts:
		if str(alert.get("title", "")) == title:
			count += 1
	return count

# -----------------------------------------------------------------------------
# Colonists
# -----------------------------------------------------------------------------

func _everyone_idle(sim: ColonySim) -> void:
	for c: Dictionary in sim.colonists:
		c["state"] = "idle"

## A healthy, well-fed colonist who is a little tired and has nothing to do.
func _rested(sim: ColonySim, index: int) -> Dictionary:
	var c: Dictionary = sim.colonists[index]
	for need: String in ["hunger", "warmth", "hygiene"]:
		c["needs"][need] = 100.0
	c["needs"]["fatigue"] = 50.0
	c["health"] = 100.0
	c["waiting_for_care"] = false
	c["action_data"] = {}
	c["state"] = "idle"
	return c

func _no_green_thumbs(sim: ColonySim) -> void:
	for c: Dictionary in sim.colonists:
		c["traits"].erase("green_thumb")

# -----------------------------------------------------------------------------
# Buildings and fires
# -----------------------------------------------------------------------------

func _kitchen(sim: ColonySim) -> Dictionary:
	return _build(sim, "cookhouse")

func _farm_plot(sim: ColonySim, growth: float) -> Dictionary:
	var plot := _build(sim, "farm_plot")
	plot["planted"] = true
	plot["growth"] = growth
	return plot

## Puts up a finished building, free of charge.
func _build(sim: ColonySim, key: String) -> Dictionary:
	var spot := _clear_ground(sim, key)
	_check(spot.x >= 0, "there is room for a %s" % key.replace("_", " "))
	if spot.x < 0:
		return {}
	return sim._add_building(key, spot, true, false)

## Free ground for a building, too far from the hearth for a fire to leap across.
func _clear_ground(sim: ColonySim, key: String) -> Vector2i:
	var size: Vector2i = HFDefs.building_size(key)
	for y in range(2, sim.map_h - size.y - 2):
		for x in range(2, sim.map_w - size.x - 2):
			var origin := Vector2i(x, y)
			var middle := Vector2(origin) + Vector2(size) * 0.5
			if middle.distance_to(ColonySim.COLONY_CENTER) >= FAR_FROM_HEARTH and _ground_is_free(sim, origin, size):
				return origin
	return Vector2i(-1, -1)

func _ground_is_free(sim: ColonySim, origin: Vector2i, size: Vector2i) -> bool:
	for y in range(origin.y, origin.y + size.y):
		for x in range(origin.x, origin.x + size.x):
			var tile: Dictionary = sim.tiles[y][x]
			if str(tile["terrain"]) == "water" or int(tile["building_id"]) != -1 or str(tile["object"]) != "":
				return false
	return true

func _put_out_fires(sim: ColonySim) -> void:
	for b: Dictionary in sim.buildings:
		b["burning"] = 0.0
		b["hp"] = b["max_hp"]

## Whether the kitchen catches fire when the dice start from this seed.
func _catches_fire(sim: ColonySim, kitchen: Dictionary, dice_seed: int) -> bool:
	_put_out_fires(sim)
	sim.rng.seed = dice_seed
	sim._update_fires()
	var caught := float(kitchen.get("burning", 0.0)) > 0.0
	_put_out_fires(sim)
	return caught

# -----------------------------------------------------------------------------
# Animals
# -----------------------------------------------------------------------------

## With four peaceful animals about, a quiet hour rolls for wolves and nothing else.
func _add_rabbit(sim: ColonySim) -> void:
	sim._spawn_animal("rabbit", Vector2i(30, 12))
	_check(sim.animals.size() - _wolves(sim) >= 4, "the colony has all the peaceful animals it wants")

func _wolves(sim: ColonySim) -> int:
	var count := 0
	for animal: Dictionary in sim.animals:
		if bool(animal.get("hostile", false)):
			count += 1
	return count

func _send_wolves_home(sim: ColonySim) -> void:
	for i in range(sim.animals.size() - 1, -1, -1):
		if bool(sim.animals[i].get("hostile", false)):
			sim.animals.remove_at(i)

## Whether a quiet hour brings a wolf when the dice start from this seed.
func _wolf_comes(sim: ColonySim, dice_seed: int) -> bool:
	_send_wolves_home(sim)
	sim.flavor_timer = 0.0
	sim.rng.seed = dice_seed
	sim._update_ambient_events(1.0)
	var came := _wolves(sim) > 0
	_send_wolves_home(sim)
	return came

# -----------------------------------------------------------------------------
# Loaded dice: each returns the first seed that rolls as asked, or -1
# -----------------------------------------------------------------------------

## The first roll lands between `low` and `high`.
func _seed_rolling(low: float, high: float) -> int:
	var dice := RandomNumberGenerator.new()
	for n in range(1, SEED_SEARCH_LIMIT):
		dice.seed = n
		var roll := dice.randf()
		if roll >= low and roll < high:
			return n
	return -1

## The frost bites into a seedling, then kills it.
func _seed_for_frost_kill() -> int:
	var dice := RandomNumberGenerator.new()
	for n in range(1, SEED_SEARCH_LIMIT):
		dice.seed = n
		dice.randf_range(0.15, 0.55)
		if dice.randf() < 0.27:
			return n
	return -1

## A quiet hour gets as far as asking for a wolf, that roll lands between `low` and
## `high`, and the wolf would have somewhere to step onto the map.
func _seed_for_wolf_roll(sim: ColonySim, low: float, high: float) -> int:
	var dice := RandomNumberGenerator.new()
	for n in range(1, SEED_SEARCH_LIMIT):
		dice.seed = n
		dice.randf_range(180.0, 380.0)
		if dice.randf() >= WOLF_GATE * 0.9:
			continue
		var roll := dice.randf()
		if roll < low or roll >= high:
			continue
		var edge := Vector2i(dice.randi_range(3, 9), dice.randi_range(3, sim.map_h - 4))
		if sim._nearest_walkable(edge).x >= 0:
			return n
	return -1

# -----------------------------------------------------------------------------
# The game's screens
# -----------------------------------------------------------------------------

func _button(part: Node, label: String) -> Button:
	for button: Button in part.find_children("*", "Button", true, false):
		if button.text == label:
			return button
	return null

func _press(part: Node, label: String) -> void:
	var button := _button(part, label)
	_check(button != null, "there is a \"%s\" button" % label)
	if button != null:
		button.pressed.emit()

func _toast_shown(hud: Control, text: String) -> bool:
	for label: Label in hud.toast_box.find_children("*", "Label", true, false):
		if label.text == text:
			return true
	return false

## Offers real weather afresh, as to a player who has never been asked.
func _ask_again() -> void:
	_world.set_mode(RealWorldScript.MODE_CLOCK)
	_world.asked = false
	_world.changed.emit()

## Lets the colony look up at the sky, then brings the top bar up to date.
func _shown(hud: Control) -> void:
	await _frames(3)
	hud._refresh_game()

func _frames(count: int) -> void:
	for i in count:
		await process_frame

# -----------------------------------------------------------------------------
# The pretend internet
# -----------------------------------------------------------------------------

func _point_at(address: String) -> void:
	_world.ip_lookup_url = address + IP_PATH
	_world.geocoding_url = address + SEARCH_PATH
	_world.forecast_url = address + FORECAST_PATH

## Waits for the lookup under way to end, whether well or badly.
func _settle(what: String) -> void:
	await _frames(2)
	var deadline := Time.get_ticks_msec() + SETTLE_MSEC
	while _world.busy and Time.get_ticks_msec() < deadline:
		await process_frame
	_check(not _world.busy, "%s comes to an end" % what)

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

## An address on this computer where nothing is listening.
func _closed_address() -> String:
	var probe := TCPServer.new()
	probe.listen(0, "127.0.0.1")
	var port := probe.get_local_port()
	probe.stop()
	return "http://127.0.0.1:%d" % port

func _tidy() -> void:
	_server.stop()
	for sim: ColonySim in _sims:
		sim.free()
	_sims.clear()
	if FileAccess.file_exists(SETTINGS_PATH):
		DirAccess.remove_absolute(SETTINGS_PATH)
