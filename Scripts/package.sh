#!/bin/zsh
set -eu
cd "${0:A:h:h}"

pi_bin=$(command -v pi)
node_bin=$(command -v node)
macos_version=$(swift package dump-package | plutil -extract platforms.0.version raw -)
mkdir -p .build
# Use the installed SDK and the deployment target declared in Package.swift.
swiftc -O -swift-version 6 -parse-as-library -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
    -target "$(uname -m)-apple-macosx${macos_version}" Sources/Longterm/*.swift -o .build/Longterm

icons=.build/AppIcon.iconset
mkdir -p "$icons"
for size in 16 32 128 256 512; do
    sips -Z "$size" Resources/AppIcon.png --out "$icons/icon_${size}x${size}.png" >/dev/null
    sips -Z "$((size * 2))" Resources/AppIcon.png --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil --convert icns "$icons" --output .build/AppIcon.icns

app="$PWD/dist/$(plutil -extract CFBundleName raw Resources/Info.plist).app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/Longterm "$app/Contents/MacOS/Longterm.new"
mv -f "$app/Contents/MacOS/Longterm.new" "$app/Contents/MacOS/Longterm"
cp Resources/Info.plist "$app/Contents/"
plutil -insert LSMinimumSystemVersion -string "$macos_version" "$app/Contents/Info.plist"
cp .build/AppIcon.icns "$app/Contents/Resources/"
cp -R Sources/Longterm/Resources/. "$app/Contents/Resources/"
# Finder launches apps without the PATH from the user's shell.
plutil -insert LongtermBinPath -string "${pi_bin:h}:${node_bin:h}" "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
# Replacing resources in place leaves the bundle directory's modification date unchanged.
touch "$app"
echo "$app"
