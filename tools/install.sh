#!/bin/sh
# Builds Blood Finder and copies it to /Applications. Quit the app first.
set -e
cd "$(dirname "$0")/.."
sh tools/bundle.sh
ditto "Blood Finder.app" "/Applications/Blood Finder.app"
echo "installed in /Applications"
