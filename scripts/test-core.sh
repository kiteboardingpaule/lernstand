#!/bin/zsh
# Tests des Core-Pakets. Mit Xcode reicht `swift test`; mit den Command Line Tools
# allein braucht Swift Testing den Framework-Pfad, und das Foundation-Overlay ist dort kaputt.
set -euo pipefail
cd "${0:A:h}/../Packages/SemesterCore"

if xcode-select -p | grep -q CommandLineTools; then
    F=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
    swift test -Xswiftc -F -Xswiftc $F -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays \
        -Xlinker -F -Xlinker $F -Xlinker -rpath -Xlinker $F "$@"
else
    swift test "$@"
fi
