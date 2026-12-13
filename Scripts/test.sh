#!/bin/zsh
set -eu
cd "${0:A:h:h}"

# Standalone Command Line Tools may ship Testing macros outside swiftc's default plug-in path.
plugins="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
if [[ -d "$plugins" ]]; then
    swift test --disable-xctest -Xswiftc -plugin-path -Xswiftc "$plugins"
else
    swift test
fi
