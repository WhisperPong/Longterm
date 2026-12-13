#!/bin/zsh
set -eu
cd "${0:A:h:h}"
npm --prefix iOS/Agent run build
out=.build/ios-tests
mkdir -p "$out"
cp iOS/Generated/LongtermAgent.js "$out/"
xcrun swiftc -swift-version 6 -parse-as-library -module-cache-path "$PWD/.build/ModuleCache" \
    Sources/Longterm/{Library,Localization,DailySchedule,PiPrompt}.swift \
    iOS/Longterm/*.swift iOS/Tests/*.swift -o "$out/LongtermTests"
"$out/LongtermTests"
