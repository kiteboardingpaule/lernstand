#!/bin/zsh
# Baut die App. Mit `--install` landet sie in /Applications („Programme“).
set -euo pipefail
cd "${0:A:h}/.."

if xcode-select -p | grep -q CommandLineTools; then
    echo "Xcode ist nicht aktiv. Einmal ausführen: sudo xcode-select -s /Applications/Xcode.app" >&2
    exit 1
fi
command -v xcodegen >/dev/null || brew install xcodegen

xcodegen generate --quiet
# „.noindex“ im Namen: Sonst bietet Spotlight die Kopien im Build-Ordner vor der echten App an.
configuration=Debug
[[ "${1:-}" == "--install" ]] && configuration=Release

xcodebuild -project SemesterProgress.xcodeproj -scheme SemesterProgress -configuration $configuration \
    -derivedDataPath build.noindex -destination 'platform=macOS' -quiet build

app="build.noindex/Build/Products/$configuration/Lernstand.app"
echo "Gebaut: $app"

if [[ "${1:-}" == "--install" ]]; then
    # Feste Signatur: Daran erkennt macOS die App nach einem Update wieder und behält z. B. die Kalender-Freigabe.
    # Das Zertifikat liegt nur im Anmelde-Schlüsselbund dieses Macs (Schlüsselbundverwaltung → „Semester Progress lokal“).
    identity="Semester Progress lokal"
    if security find-certificate -c "$identity" >/dev/null 2>&1; then
        codesign --force --deep -s "$identity" "$app" || { echo "Signieren fehlgeschlagen, nichts installiert" >&2; exit 1; }
    else
        echo "Zertifikat „$identity“ fehlt: nur ad hoc signiert, macOS fragt wieder nach dem Kalender-Zugriff" >&2
    fi
    # Bis Version 34 hieß die App „Semester Progress“.
    rm -rf "/Applications/Lernstand.app" "/Applications/Semester Progress.app"
    cp -R "$app" /Applications/
    # Nur die installierte Kopie bei macOS anmelden, die im Build-Ordner abmelden.
    lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
    for copy in build.noindex/Build/Products/*/"Lernstand.app"; do
        "$lsregister" -u "$copy" 2>/dev/null || true
    done
    "$lsregister" -f "/Applications/Lernstand.app"
    echo "Installiert: /Applications/Lernstand.app"
fi
