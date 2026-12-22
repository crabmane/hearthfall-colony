#!/usr/bin/env bash
# Builds the desktop downloads into builds/release/:
#   HearthfallColony-windows.zip, -linux.tar.gz, -linux-arm64.tar.gz and -macos.zip
# Needs Node, zip, and Godot 4.7.2 with its export templates. GODOT names the program
# if it is not on the path. docs/desktop-builds.md has the details.
set -euo pipefail
cd "$(dirname "$0")/.."
godot="${GODOT:-godot}"
release=builds/release
log=builds/build.log
rm -rf builds
mkdir -p "$release" builds/{windows,linux,linux-arm64,macos}
: > "$log"

node tools/restore_assets.mjs
echo "Importing the pictures and fonts"
"$godot" --headless --path . --import >> "$log" 2>&1

export_build() {
	echo "Exporting $1"
	"$godot" --headless --path . --export-release "$1" >> "$log" 2>&1 || { tail -n 20 "$log"; exit 1; }
	[ -s "$2" ] || { tail -n 20 "$log"; echo "There is no $2."; exit 1; }
}
export_build "Windows" builds/windows/HearthfallColony.exe
export_build "Linux" builds/linux/HearthfallColony.x86_64
export_build "Linux ARM" builds/linux-arm64/HearthfallColony.arm64
export_build "macOS" builds/macos/HearthfallColony.zip
if grep -E "^(SCRIPT )?ERROR:" "$log"; then
	echo "The builds have the errors above. The whole log is $log."
	exit 1
fi

echo "Packing"
licenses="$PWD/builds/LICENSES.txt"
"$godot" --headless --path . --script tools/write_licenses.gd -- "$licenses" >> "$log" 2>&1
for system in windows linux linux-arm64 macos; do
	cp "$licenses" "builds/$system/"
	cp "docs/desktop/${system%-arm64}.txt" "builds/$system/READ ME FIRST.txt"
done
(cd builds/windows && zip -q -r "../release/HearthfallColony-windows.zip" .)
# A tar file keeps the permission to run, which a zip made here would lose.
for system in linux linux-arm64; do
	chmod +x builds/$system/HearthfallColony.*
	tar -czf "$release/HearthfallColony-$system.tar.gz" --owner=0 --group=0 --transform 's,^\.,HearthfallColony,' -C "builds/$system" .
done
(cd builds/macos && zip -q HearthfallColony.zip LICENSES.txt "READ ME FIRST.txt" && mv HearthfallColony.zip "../release/HearthfallColony-macos.zip")
ls -l "$release"
