#!/bin/sh
# Builds "Blood Finder.app" from source, next to the project.
# A stable certificate keeps the macOS permissions between versions; without one it signs locally.
set -e
cd "$(dirname "$0")/.."
A="Blood Finder.app"
blood build -o velo
mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"
cp assets/Info.plist "$A/Contents/Info.plist"
cp assets/AppIcon.icns "$A/Contents/Resources/AppIcon.icns"
cp velo "$A/Contents/MacOS/Velo"
id=$(security find-identity -v -p codesigning | awk '/Apple Development|Developer ID/ { print $2; exit }')
codesign --force --deep -s "${id:--}" "$A"
codesign --verify --deep "$A"
echo "built $A"
