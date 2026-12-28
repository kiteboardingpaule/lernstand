#!/bin/zsh
# Baut „Semester Progress Beta“ nach ~/Applications: eigene Kennung, eigene Daten, die richtige App bleibt unberührt.
# Beim ersten Mal (oder mit --frische-daten) bekommt die Beta eine Kopie der echten Daten.
set -euo pipefail
cd "${0:A:h}/.."
support="$HOME/Library/Application Support"
app="$HOME/Applications/Semester Progress Beta.app"
data="$support/SemesterProgress-Beta"
identifier=local.paul.SemesterProgress.Beta

osascript -e "if application id \"$identifier\" is running then tell application id \"$identifier\" to quit" 2>/dev/null || true
for i in {1..20}; do pgrep -f "Semester Progress Beta.app/Contents/MacOS" >/dev/null || break; sleep 0.5; done

xcodegen generate --quiet
xcodebuild -project SemesterProgress.xcodeproj -scheme SemesterProgress -configuration Release \
    -derivedDataPath build.noindex -destination 'platform=macOS' -quiet build
rm -rf "$app"
ditto "build.noindex/Build/Products/Release/Semester Progress.app" "$app"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $identifier" -c "Set :CFBundleDisplayName Semester Progress Beta" \
    -c "Delete :CFBundleURLTypes" \
    -c "Set :CFBundleName Semester Progress Beta" "$app/Contents/Info.plist"
codesign --force --deep -s - "$app" 2>/dev/null

if [[ ! -f "$data/SemesterProgress.store" || "${1:-}" == "--frische-daten" ]]; then
    if [[ -d "$data" ]]; then mv "$data" "$data-alt-$(date +%Y%m%d-%H%M%S)"; fi
    mkdir -p "$data"
    sqlite3 "$support/SemesterProgress/SemesterProgress.store" ".backup '$data/SemesterProgress.store'"
    # Keine doppelten Mitteilungen und kein zweites Symbol in der Menüleiste.
    defaults write $identifier remindersEnabled -bool false
    defaults write $identifier showMenuBar -bool false
    echo "Daten kopiert"
fi
echo "Installiert: $app"
