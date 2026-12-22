extends SceneTree

# Writes the licences that go with a desktop build: Godot's own, those of the
# libraries inside it, and those of the game's fonts.
#   godot --headless --path . --script tools/write_licenses.gd -- <file>

const FONTS := [
	"res://assets/template/fonts/Figtree-OFL.txt",
	"res://assets/template/fonts/NotoSansSC-OFL.txt",
	"res://assets/template/fonts/display/Sora-OFL.txt",
]
const LINE := "\n\n----------------------------------------------------------------\n\n"

func _init() -> void:
	var parts: Array[String] = ["Hearthfall Colony is made with Godot Engine %s.\n\n%s" % [Engine.get_version_info()["string"], Engine.get_license_text()]]
	for font: String in FONTS:
		parts.append(FileAccess.get_file_as_string(font))
	var inside := "Godot Engine contains these works:"
	for work: Dictionary in Engine.get_copyright_info():
		inside += "\n\n" + str(work["name"])
		for part: Dictionary in work["parts"]:
			for holder: String in part["copyright"]:
				inside += "\n  (c) " + holder
			inside += "\n  License: " + str(part["license"])
	parts.append(inside)
	var texts := Engine.get_license_info()
	for title: String in texts:
		parts.append("%s\n\n%s" % [title, texts[title]])
	for text: String in parts:
		if text.strip_edges().is_empty():
			push_error("A licence is empty.")
			quit(1)
			return
	var file := FileAccess.open(OS.get_cmdline_user_args()[0], FileAccess.WRITE)
	file.store_string(LINE.join(parts) + "\n")
	quit(0)
