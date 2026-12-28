#!/bin/sh
# Builds "Blood Finder.app" from source, next to the project.
# Pass `--install` to copy into /Applications/Blood Finder.app and refresh the background menu bar agent.
# A stable certificate keeps the macOS permissions between versions; without one it signs locally.
set -e
cd "$(dirname "$0")/.."
A="Blood Finder.app"
blood build -o blood-finder
swiftc -O -framework AppKit -framework IOKit menubar/Theme.swift menubar/Telemetry.swift menubar/DitherGraphics.swift menubar/Actions.swift menubar/Clipboard.swift menubar/PopoverView.swift menubar/main.swift -o blood-finder-monitor
mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"
rm -f "$A/Contents/MacOS/Velo" "$A/Contents/MacOS/VeloMonitor"
cp assets/Info.plist "$A/Contents/Info.plist"
cp assets/AppIcon.icns "$A/Contents/Resources/AppIcon.icns"
cp blood-finder "$A/Contents/MacOS/BloodFinder"
cp blood-finder-monitor "$A/Contents/MacOS/BloodFinderMonitor"
id=$(security find-identity -v -p codesigning | awk '/Apple Development|Developer ID/ { print $2; exit }')
codesign --force --deep -s "${id:--}" "$A"
codesign --verify --deep "$A"
echo "built $A"

if [ "${1:-}" = "--install" ]; then
    DST="/Applications/Blood Finder.app"
    # Stop any previous monitor instances cleanly before replacing the bundle
    pkill -x VeloMonitor 2>/dev/null || true
    pkill -x BloodFinderMonitor 2>/dev/null || true
    rm -rf "$DST"
    cp -R "$A" "$DST"
    "$DST/Contents/MacOS/BloodFinderMonitor" --install-agent
    echo "installed $DST and started background menu bar agent"
fi
