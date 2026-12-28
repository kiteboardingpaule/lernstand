#!/bin/zsh
# Startet eine Test-App „Semester Probe“ mit einer Kopie der echten Daten: zum Durchklicken, ohne etwas zu verändern.
set -euo pipefail
cd "${0:A:h}/.."
folder="${1:?Ordner für Kopie und App angeben}"
mkdir -p "$folder"
pkill -f "Semester Probe.app/Contents/MacOS" 2>/dev/null && sleep 1 || true
xcodegen generate --quiet
xcodebuild -project SemesterProgress.xcodeproj -scheme SemesterProgress -derivedDataPath build.noindex \
    -destination 'platform=macOS,arch=arm64' -quiet build
app="$folder/Semester Probe.app"
rm -rf "$app"
ditto "build.noindex/Build/Products/Debug/Semester Progress.app" "$app"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier local.paul.SemesterProbe" -c "Set :CFBundleDisplayName Semester Probe" \
    -c "Delete :CFBundleURLTypes" \
    -c "Set :CFBundleName Semester Probe" "$app/Contents/Info.plist"
codesign --force --deep -s - "$app" 2>/dev/null
store="$folder/Probe-$(date +%H%M%S).store"
sqlite3 "$HOME/Library/Application Support/SemesterProgress/SemesterProgress.store" ".backup '$store'"
defaults write local.paul.SemesterProbe showMenuBar -bool false
defaults write local.paul.SemesterProbe remindersEnabled -bool false
open -g --env SEMESTER_PROGRESS_STORE="$store" "$app"
echo "Läuft mit $store"
