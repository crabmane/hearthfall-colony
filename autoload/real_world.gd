extends Node
## The colony's link to the real world.
##
## This computer's clock gives the time of day and the date, and so the season.
## When the player allows it, a weather report for the computer's location gives
## the weather too. Nothing here needs the internet to work: the clock needs
## none, and without a weather report the colony falls back on its own weather.
##
## ColonySim reads all of this through sky_snapshot(). Nothing else in the
## simulation knows about the network.

signal changed
## Emitted when a weather lookup ends, with or without a new report.
signal refresh_finished(got_report: bool)

const SETTINGS_VERSION := 1
const MODE_OFF := "off"
const MODE_CLOCK := "clock"
const MODE_WEATHER := "weather"
const MODES: Array[String] = [MODE_OFF, MODE_CLOCK, MODE_WEATHER]
const HEMISPHERES: Array[String] = ["auto", "north", "south"]

## A weather report is used for an hour. After that the colony's own weather
## takes over until a new report arrives.
const REPORT_MAX_AGE := 3600.0
const REFRESH_SECONDS := 900.0
## The wait after each failed lookup in a row. The quick first one is only for
## when nothing answered at all, which is often over in a moment. A service that
## did answer, but not with the weather, is given longer.
const RETRY_SECONDS: Array[float] = [3.0, 30.0, 120.0, 300.0]
## The time for a whole request. A service can have several addresses, and a dead
## one is only given up on after limits/tcp/connect_timeout_seconds in the
## project's network settings. This leaves time to try four.
const REQUEST_TIMEOUT := 20.0
const NO_INTERNET := "No internet right now."
const MAX_BODY_BYTES := 1048576
const MAX_CITY_LENGTH := 80
## Wind from this speed (km/h) counts as a storm, whatever the sky looks like.
const STORM_WIND_KMH := 62.0
## A clear sky from this temperature (°C) counts as a heatwave.
const HEATWAVE_C := 32.0
const OWN_WEATHER_NOTE := "The colony is using its own weather for now."
const CREDIT_TEXT := "Weather data by Open-Meteo.com"
const CREDIT_URL := "https://open-meteo.com/"

## Short codes people type after a city, as in "Austin, TX" or "Toronto, ON",
## by country. The weather service only knows the full names.
const REGION_CODES := {
	"US": {
		"AL": "Alabama", "AK": "Alaska", "AZ": "Arizona", "AR": "Arkansas", "CA": "California",
		"CO": "Colorado", "CT": "Connecticut", "DE": "Delaware", "DC": "District of Columbia",
		"FL": "Florida", "GA": "Georgia", "HI": "Hawaii", "ID": "Idaho", "IL": "Illinois",
		"IN": "Indiana", "IA": "Iowa", "KS": "Kansas", "KY": "Kentucky", "LA": "Louisiana",
		"ME": "Maine", "MD": "Maryland", "MA": "Massachusetts", "MI": "Michigan", "MN": "Minnesota",
		"MS": "Mississippi", "MO": "Missouri", "MT": "Montana", "NE": "Nebraska", "NV": "Nevada",
		"NH": "New Hampshire", "NJ": "New Jersey", "NM": "New Mexico", "NY": "New York",
		"NC": "North Carolina", "ND": "North Dakota", "OH": "Ohio", "OK": "Oklahoma", "OR": "Oregon",
		"PA": "Pennsylvania", "RI": "Rhode Island", "SC": "South Carolina", "SD": "South Dakota",
		"TN": "Tennessee", "TX": "Texas", "UT": "Utah", "VT": "Vermont", "VA": "Virginia",
		"WA": "Washington", "WV": "West Virginia", "WI": "Wisconsin", "WY": "Wyoming",
	},
	"CA": {
		"AB": "Alberta", "BC": "British Columbia", "MB": "Manitoba", "NB": "New Brunswick",
		"NL": "Newfoundland and Labrador", "NS": "Nova Scotia", "NT": "Northwest Territories",
		"NU": "Nunavut", "ON": "Ontario", "PE": "Prince Edward Island", "QC": "Quebec",
		"SK": "Saskatchewan", "YT": "Yukon",
	},
	"AU": {
		"ACT": "Australian Capital Territory", "NSW": "New South Wales", "NT": "Northern Territory",
		"QLD": "Queensland", "SA": "South Australia", "TAS": "Tasmania", "VIC": "Victoria",
		"WA": "Western Australia",
	},
}
## Everyday names for a country that are not its official name or code.
const COUNTRY_ALIASES := {
	"uk": "GB", "britain": "GB", "great britain": "GB", "usa": "US", "america": "US",
	"uae": "AE", "holland": "NL",
}

var settings_path := "user://real_sky.json"
var forecast_url := "https://api.open-meteo.com/v1/forecast"
var geocoding_url := "https://geocoding-api.open-meteo.com/v1/search"
var ip_lookup_url := "https://ipwho.is/"
## Tests set these to control the clock: a Callable that returns Unix seconds,
## and this computer's offset from UTC in seconds.
var clock_override: Callable = Callable()
var utc_offset_override: Variant = null

var mode: String = MODE_CLOCK
## True once the player has answered the one-time question about real weather.
var asked: bool = false
## The city the player typed, or "" to locate this computer by its internet address.
var city: String = ""
var hemisphere: String = "auto"
## Where the weather is for: name, latitude, longitude, source ("city" or "ip")
## and, for a typed city, the text it was found by.
var place: Dictionary = {}
## The last weather report: weather, temperature, fetched_at, latitude, longitude.
var report: Dictionary = {}
var busy: bool = false
var last_error: String = ""

var _http: HTTPRequest
var _timer: Timer
var _step: String = ""
var _qualifier: String = ""
var _failures: int = 0
var _located_this_session: bool = false
var _city_not_found: String = ""

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_http = HTTPRequest.new()
	_http.timeout = REQUEST_TIMEOUT
	_http.body_size_limit = MAX_BODY_BYTES
	add_child(_http)
	_http.request_completed.connect(_on_request_completed)
	_timer = Timer.new()
	_timer.one_shot = true
	add_child(_timer)
	_timer.timeout.connect(refresh)
	load_settings()
	if mode == MODE_WEATHER:
		refresh.call_deferred()

# --- What the colony reads -------------------------------------------------

## The sky right now, for ColonySim. {"real": false} leaves the colony on its
## own clock. Weather and temperature are only present with a usable report.
func sky_snapshot() -> Dictionary:
	if mode == MODE_OFF:
		return {"real": false}
	var now := now_unix()
	var local := Time.get_datetime_dict_from_unix_time(int(floor(now)) + utc_offset_seconds())
	var snapshot := {
		"real": true,
		"year": int(local["year"]),
		"month": int(local["month"]),
		"day": int(local["day"]),
		"hour": int(local["hour"]),
		"minute": int(local["minute"]),
		"second": int(local["second"]),
		"season": season_for(int(local["month"]), southern()),
		"place": place_name(),
	}
	if has_live_weather(now):
		snapshot["weather"] = str(report["weather"])
		snapshot["temperature"] = float(report["temperature"])
	return snapshot

func now_unix() -> float:
	if clock_override.is_valid():
		return float(clock_override.call())
	return Time.get_unix_time_from_system()

## This computer's offset from UTC in seconds, daylight saving included.
func utc_offset_seconds() -> int:
	if utc_offset_override != null:
		return int(utc_offset_override)
	return int(Time.get_time_zone_from_system().get("bias", 0)) * 60

func has_live_weather(now: float = -1.0) -> bool:
	if mode != MODE_WEATHER or report.is_empty():
		return false
	var age := (now if now >= 0.0 else now_unix()) - float(report.get("fetched_at", 0.0))
	# A report "from the future" means the clock was set back: do not trust it.
	return age <= REPORT_MAX_AGE and age >= -300.0

func southern() -> bool:
	if hemisphere == "south":
		return true
	if hemisphere == "north" or place.is_empty():
		return false
	return float(place.get("latitude", 0.0)) < 0.0

func place_name() -> String:
	return str(place.get("name", ""))

## Seasons by the calendar: spring is March to May in the north, and the
## southern half of the world runs half a year apart. 0 spring … 3 winter.
static func season_for(month: int, south: bool) -> int:
	var north := 3
	if month >= 3 and month <= 5:
		north = 0
	elif month >= 6 and month <= 8:
		north = 1
	elif month >= 9 and month <= 11:
		north = 2
	return (north + 2) % 4 if south else north

## Turns a weather report into one of the colony's seven kinds of weather.
## `code` is a WMO weather code as Open-Meteo reports it.
static func weather_for(code: int, temperature: float, wind_kmh: float) -> String:
	var key := "overcast"
	if code in [0, 1, 2]:
		key = "clear"
	elif code in [45, 48]:
		key = "fog"
	elif code in [51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 80, 81, 82]:
		key = "rain"
	elif code in [71, 73, 75, 77, 85, 86]:
		key = "snow"
	elif code in [95, 96, 99]:
		key = "storm"
	if wind_kmh >= STORM_WIND_KMH and key != "snow":
		key = "storm"
	if key == "clear" and temperature >= HEATWAVE_C:
		key = "heatwave"
	return key

# --- What the settings screen changes ---------------------------------------

func set_mode(value: String) -> void:
	if not value in MODES:
		return
	asked = true
	if value != mode:
		mode = value
		_cancel()
	save_settings()
	if mode == MODE_WEATHER and not busy and not _timer_running():
		refresh()
	changed.emit()

## Records that the player answered the one-time question without changing anything.
func mark_asked() -> void:
	if asked:
		return
	asked = true
	save_settings()
	changed.emit()

## Sets the city to show the weather for. "" goes back to locating this computer.
func set_city(text: String) -> void:
	city = text.strip_edges().left(MAX_CITY_LENGTH)
	_city_not_found = ""
	if city == "" and str(place.get("source", "")) == "city":
		place = {}
		report = {}
	_cancel()
	save_settings()
	if mode == MODE_WEATHER:
		refresh()
	changed.emit()

func set_hemisphere(value: String) -> void:
	if not value in HEMISPHERES or value == hemisphere:
		return
	hemisphere = value
	save_settings()
	changed.emit()

## One or two plain sentences on what the sky is doing, for the settings screen.
func status_text() -> String:
	if mode == MODE_OFF:
		return "The colony keeps its own clock, seasons and weather."
	if mode == MODE_CLOCK:
		return "The sky follows this computer's clock and calendar. Nothing is sent over the internet."
	var lines := PackedStringArray()
	if city_problem() != "":
		lines.append(city_problem())
	if has_live_weather():
		var minutes := int(floor((now_unix() - float(report.get("fetched_at", 0.0))) / 60.0))
		var age := "just now" if minutes < 1 else "%d min ago" % minutes
		var label := str(HFDefs.WEATHER.get(str(report.get("weather", "")), {}).get("name", "")).to_lower()
		lines.append("%s: %d°C, %s. Updated %s." % [place_name(), int(round(float(report.get("temperature", 0.0)))), label, age])
	elif busy:
		lines.append("Looking up the weather…")
	else:
		if last_error != "" and last_error != city_problem():
			lines.append(last_error)
		lines.append(OWN_WEATHER_NOTE)
	return " ".join(lines)

## Says so when the typed city could not be found. "" otherwise.
func city_problem() -> String:
	if city == "" or _city_not_found != city:
		return ""
	var text := "Could not find \"%s\". Check the spelling, or add a state or country after a comma." % city
	if not place.is_empty():
		text += " Still showing %s." % place_name()
	return text

func next_refresh_seconds() -> float:
	return _timer.time_left if _timer_running() else -1.0

# --- Settings on disk -------------------------------------------------------

func load_settings() -> void:
	mode = MODE_CLOCK
	asked = false
	city = ""
	hemisphere = "auto"
	place = {}
	report = {}
	if not FileAccess.file_exists(settings_path):
		return
	var file := FileAccess.open(settings_path, FileAccess.READ)
	if file == null:
		return
	var json := JSON.new()
	var parsed := json.parse(file.get_as_text()) == OK
	file.close()
	if not parsed or not json.data is Dictionary:
		return
	var data: Dictionary = json.data
	if not _is_number(data.get("version")) or int(data["version"]) != SETTINGS_VERSION:
		return
	var saved_mode := str(data.get("mode", MODE_CLOCK))
	mode = saved_mode if saved_mode in MODES else MODE_CLOCK
	asked = data.get("asked") is bool and bool(data["asked"])
	if data.get("city") is String:
		city = str(data["city"]).strip_edges().left(MAX_CITY_LENGTH)
	var saved_hemisphere := str(data.get("hemisphere", "auto"))
	hemisphere = saved_hemisphere if saved_hemisphere in HEMISPHERES else "auto"
	place = _clean_place(data.get("place"))
	# A city-sourced place only makes sense while that city is still the one typed.
	if str(place.get("source", "")) == "city" and city == "":
		place = {}
	report = _clean_report(data.get("report"))
	if not _report_is_for_place():
		report = {}

func save_settings() -> void:
	var file := FileAccess.open(settings_path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify({
		"version": SETTINGS_VERSION,
		"mode": mode,
		"asked": asked,
		"city": city,
		"hemisphere": hemisphere,
		"place": place,
		"report": report,
	}, "\t"))
	file.close()

# --- Weather lookups --------------------------------------------------------

## Fetches a weather report, finding the place first when needed. Does nothing
## unless real weather is switched on.
func refresh() -> void:
	if mode != MODE_WEATHER or busy or not is_inside_tree():
		return
	_timer.stop()
	busy = true
	if city != "" and not _place_matches_city():
		if _city_not_found == city:
			_use_known_place(city_problem())
		else:
			_start_geocode()
	elif city == "" and (place.is_empty() or not _located_this_session):
		_request("ip", "%s?fields=success,message,city,region,country_code,latitude,longitude" % ip_lookup_url)
	else:
		_use_known_place("")
	changed.emit()

func _start_geocode() -> void:
	var name_part := city
	_qualifier = ""
	var comma := city.find(",")
	if comma >= 0:
		name_part = city.substr(0, comma).strip_edges()
		_qualifier = city.substr(comma + 1).strip_edges()
	# Many towns share a name, so ask for every match the service will give
	# (100 at most) and choose among them here.
	_request("geocode", "%s?name=%s&count=100&language=en&format=json" % [geocoding_url, name_part.uri_encode()])

func _start_forecast() -> void:
	# Two decimal places is about a kilometre: enough for the weather, and it
	# is all that leaves this computer.
	_request("forecast", "%s?latitude=%.2f&longitude=%.2f&current=temperature_2m,weather_code,wind_speed_10m" % [
		forecast_url, float(place.get("latitude", 0.0)), float(place.get("longitude", 0.0))])

## Carries on with the place already known, or stops when there is none.
func _use_known_place(problem: String) -> void:
	if place.is_empty():
		_finish(false, problem, problem == "")
	else:
		_start_forecast()

func _request(step: String, url: String) -> void:
	_step = step
	if _http.request(url, PackedStringArray(["Accept: application/json"])) != OK:
		_step = ""
		_finish(false, NO_INTERNET)

func _on_request_completed(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var step := _step
	_step = ""
	var data: Variant = null
	if result == HTTPRequest.RESULT_SUCCESS:
		var json := JSON.new()
		if json.parse(body.get_string_from_utf8()) == OK:
			data = json.data
	var answered := result == HTTPRequest.RESULT_SUCCESS and code == 200 and data is Dictionary
	match step:
		"geocode":
			_on_geocode(answered, data, result, code)
		"ip":
			_on_ip(answered, data, result, code)
		"forecast":
			_on_forecast(answered, data, result, code)

func _on_geocode(answered: bool, data: Variant, result: int, code: int) -> void:
	if not answered:
		_finish(false, _trouble(result, code))
		return
	var results: Variant = (data as Dictionary).get("results")
	var found := _pick_city(results if results is Array else [], _qualifier)
	if found.is_empty():
		_city_not_found = city
		_use_known_place(city_problem())
		return
	found["source"] = "city"
	found["query"] = city
	_set_place(found)
	_start_forecast()

func _on_ip(answered: bool, data: Variant, result: int, code: int) -> void:
	var found := {}
	if answered and (data as Dictionary).get("success") is bool and bool(data["success"]):
		found = _clean_place({
			"name": _join_name([data.get("city"), data.get("region"), data.get("country_code")]),
			"latitude": data.get("latitude"),
			"longitude": data.get("longitude"),
			"source": "ip",
		})
	if found.is_empty():
		# No answer: carry on with the place found last time, if there is one.
		if not place.is_empty():
			_start_forecast()
		elif result != HTTPRequest.RESULT_SUCCESS:
			# Nothing came back at all, so typing a city would not help either.
			_finish(false, _trouble(result, code))
		else:
			_finish(false, "Could not work out where this computer is. Type your city instead.")
		return
	_located_this_session = true
	_set_place(found)
	_start_forecast()

func _on_forecast(answered: bool, data: Variant, result: int, code: int) -> void:
	var current: Variant = (data as Dictionary).get("current") if answered else null
	if not current is Dictionary or not _is_number(current.get("temperature_2m")) or not _is_number(current.get("weather_code")):
		_finish(false, _trouble(result, code))
		return
	var temperature := float(current["temperature_2m"])
	var wind := float(current["wind_speed_10m"]) if _is_number(current.get("wind_speed_10m")) else 0.0
	report = {
		"weather": weather_for(int(current["weather_code"]), temperature, wind),
		"temperature": temperature,
		"fetched_at": now_unix(),
		"latitude": float(place.get("latitude", 0.0)),
		"longitude": float(place.get("longitude", 0.0)),
	}
	save_settings()
	_finish(true, "")

func _finish(got_report: bool, problem: String, retry: bool = true) -> void:
	busy = false
	_step = ""
	last_error = problem
	if got_report:
		_failures = 0
		_timer.start(REFRESH_SECONDS)
	elif retry:
		_failures = maxi(_failures, 0 if problem == NO_INTERNET else 1) + 1
		_timer.start(RETRY_SECONDS[mini(_failures, RETRY_SECONDS.size()) - 1])
	changed.emit()
	refresh_finished.emit(got_report)

func _cancel() -> void:
	if _http != null:
		_http.cancel_request()
	if _timer != null:
		_timer.stop()
	busy = false
	_step = ""
	_failures = 0
	last_error = ""

func _set_place(found: Dictionary) -> void:
	place = found
	if not _report_is_for_place():
		report = {}
	save_settings()

## Picks the result the player meant: the first one that fits everything typed
## after the comma, such as "IL" or "IL, USA". Nothing else will do there, since
## a guess would show the wrong town's weather. With nothing typed after the
## name, the service's first result.
func _pick_city(results: Array, qualifier: String) -> Dictionary:
	var wanted: Array[String] = []
	for part in qualifier.split(",", false):
		var cleaned := part.replace(".", "").strip_edges().to_lower()
		if cleaned != "":
			wanted.append(cleaned)
	for entry: Variant in results:
		if not entry is Dictionary:
			continue
		var region := str(entry.get("admin1", ""))
		var country := str(entry.get("country", ""))
		var country_code := str(entry.get("country_code", "")).to_upper()
		var fits := true
		for part in wanted:
			if not _qualifier_fits(part, region, country, country_code):
				fits = false
				break
		if not fits:
			continue
		var found := _clean_place({
			"name": _join_name([entry.get("name"), region, country_code]),
			"latitude": entry.get("latitude"),
			"longitude": entry.get("longitude"),
			"source": "city",
		})
		if not found.is_empty():
			return found
	return {}

## Whether one thing typed after the comma names this result's region or
## country: its full name, its code, or a short form from the tables above.
static func _qualifier_fits(wanted: String, region: String, country: String, country_code: String) -> bool:
	if wanted in [region.to_lower(), country.to_lower(), country_code.to_lower()]:
		return true
	var alias := str(COUNTRY_ALIASES.get(wanted, ""))
	if alias != "" and alias == country_code:
		return true
	var codes: Dictionary = REGION_CODES.get(country_code, {})
	var full_name := str(codes.get(wanted.to_upper(), ""))
	return full_name != "" and full_name.to_lower() == region.to_lower()

func _place_matches_city() -> bool:
	return str(place.get("source", "")) == "city" and str(place.get("query", "")).to_lower() == city.to_lower()

func _report_is_for_place() -> bool:
	if report.is_empty():
		return true
	return not place.is_empty() \
		and is_equal_approx(float(report.get("latitude", 0.0)), float(place.get("latitude", 0.0))) \
		and is_equal_approx(float(report.get("longitude", 0.0)), float(place.get("longitude", 0.0)))

func _timer_running() -> bool:
	return _timer != null and not _timer.is_stopped()

func _trouble(result: int, code: int) -> String:
	if result != HTTPRequest.RESULT_SUCCESS:
		return NO_INTERNET
	if code == 429:
		return "The weather service is busy. Trying again shortly."
	return "The weather service did not answer properly."

static func _is_number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(float(value))

static func _join_name(parts: Array) -> String:
	var kept := PackedStringArray()
	for part: Variant in parts:
		var text := str(part).strip_edges() if part is String else ""
		if text != "" and not text in kept:
			kept.append(text)
	return ", ".join(kept)

## Keeps a place only when it has a real position on the globe.
static func _clean_place(value: Variant) -> Dictionary:
	if not value is Dictionary or not _is_number(value.get("latitude")) or not _is_number(value.get("longitude")):
		return {}
	var latitude := float(value["latitude"])
	var longitude := float(value["longitude"])
	if absf(latitude) > 90.0 or absf(longitude) > 180.0:
		return {}
	var source := str(value.get("source", ""))
	if not source in ["city", "ip"]:
		return {}
	var cleaned := {
		"name": str(value["name"]).left(120) if value.get("name") is String else "",
		"latitude": snappedf(latitude, 0.01),
		"longitude": snappedf(longitude, 0.01),
		"source": source,
	}
	if cleaned["name"] == "":
		cleaned["name"] = "%.2f, %.2f" % [cleaned["latitude"], cleaned["longitude"]]
	if source == "city":
		cleaned["query"] = str(value["query"]).left(MAX_CITY_LENGTH) if value.get("query") is String else ""
	return cleaned

static func _clean_report(value: Variant) -> Dictionary:
	if not value is Dictionary:
		return {}
	for key: String in ["temperature", "fetched_at", "latitude", "longitude"]:
		if not _is_number(value.get(key)):
			return {}
	if not value.get("weather") is String or not HFDefs.WEATHER.has(value["weather"]):
		return {}
	return {
		"weather": str(value["weather"]),
		"temperature": float(value["temperature"]),
		"fetched_at": float(value["fetched_at"]),
		"latitude": float(value["latitude"]),
		"longitude": float(value["longitude"]),
	}
