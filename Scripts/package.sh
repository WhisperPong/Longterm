#!/bin/zsh
set -eu
cd "${0:A:h:h}"

Scripts/prepare-agent.sh
xcodebuild -quiet -project Longterm.xcodeproj -scheme Longterm -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath .build/Xcode \
    CODE_SIGNING_ALLOWED=NO build

app=.build/Xcode/Build/Products/Release/Longterm.app
codesign --force --sign - --options runtime "$app"
codesign --verify --strict "$app"
mkdir -p dist
ditto "$app" dist/Longterm.app
codesign --verify --strict dist/Longterm.app
echo "$PWD/dist/Longterm.app"
