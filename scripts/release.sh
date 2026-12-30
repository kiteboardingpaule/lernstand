#!/bin/zsh
# Baut die committete Version, packt sie und bietet sie auf GitHub zum Herunterladen an.
# Vorher in project.yml die Version erhöhen, committen und pushen.
# `--nur-packen` erzeugt nur die ZIP-Datei, ohne etwas zu veröffentlichen.
set -euo pipefail
cd "${0:A:h}/.."
notes="${1:?Kurz beschreiben, was neu ist (oder --nur-packen)}"
version=$(sed -nE 's/.*MARKETING_VERSION: "(.*)"/\1/p' project.yml)
build=$(sed -nE 's/.*CURRENT_PROJECT_VERSION: "(.*)"/\1/p' project.yml)
[[ "$version" =~ '^([0-9]+)\.([0-9]{1,2})\.([0-9]{1,2})$' ]] || { echo "Die Version muss wie 1.2.3 aussehen, nicht „$version“" >&2; exit 1; }
expected=$(( match[1] * 10000 + match[2] * 100 + match[3] ))
[[ "$build" == "$expected" ]] || { echo "CURRENT_PROJECT_VERSION muss für $version $expected sein, nicht $build" >&2; exit 1; }
tag="v$version"
identity="Semester Progress lokal"
out="build.noindex/release"
app="$out/Lernstand.app"
zip="$out/Lernstand.zip"   # Immer derselbe Name: Darauf zeigen der Link in der README und die Suche nach Updates (`Updater.swift`).

if [[ "$notes" != "--nur-packen" ]]; then
    [[ -z "$(git status --porcelain)" ]] || { echo "Erst alles committen" >&2; exit 1; }
    git fetch --quiet
    [[ "$(git rev-parse HEAD)" == "$(git rev-parse '@{u}')" ]] || { echo "Erst pushen" >&2; exit 1; }
    # Versionen 35 und 36 verstehen nur einfache Nummern. Die erste Veröffentlichung nach dem Muster 1.2.3
    # heißt auf GitHub deshalb einmalig noch v38, damit sie sich dort von selbst meldet.
    releases=$(gh release list --limit 200 --json tagName,name --jq '.[] | "\(.tagName)\t\(.name)"')
    grep -q $'^v38\t' <<< "$releases" || tag="v38"
    ! grep -qE $'^v'"${version//./\\.}"$'\t|\tLernstand '"${version//./\\.}"'$' <<< "$releases" || { echo "$version gibt es schon: Version in project.yml erhöhen" >&2; exit 1; }
fi
# Mit wechselnder Signatur müsste jeder nach jedem Update den Kalender neu erlauben.
security find-certificate -c "$identity" >/dev/null 2>&1 || { echo "Zertifikat „$identity“ fehlt im Schlüsselbund" >&2; exit 1; }

xcodegen generate --quiet
xcodebuild -project SemesterProgress.xcodeproj -scheme SemesterProgress -configuration Release \
    -derivedDataPath build.noindex -destination 'generic/platform=macOS' -quiet build
rm -rf "$PWD/build.noindex/release"
mkdir -p "$out"
ditto "build.noindex/Build/Products/Release/Lernstand.app" "$app"
# Debug-Angaben enthalten Ordnerpfade dieses Macs.
strip -S "$app/Contents/MacOS/Lernstand" 2>/dev/null
codesign --force --deep -s "$identity" "$app"
codesign --verify --deep --strict "$app"
if grep -rqa "/Users/" "$app"; then echo "In der App stehen noch Pfade dieses Macs" >&2; exit 1; fi
ditto -c -k --norsrc --noextattr --keepParent "$app" "$zip"
echo "Gepackt: $zip (Version $version)"

if [[ "$notes" != "--nur-packen" ]]; then
    # Unter dem alten Namen noch einmal, damit früher verschickte Download-Links weiter gehen.
    cp "$zip" "$out/Semester-Progress.zip"
    gh release create "$tag" "$zip" "$out/Semester-Progress.zip" --target "$(git rev-parse HEAD)" --title "Lernstand $version" --notes "$notes"
fi
