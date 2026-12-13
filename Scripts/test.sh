#!/bin/zsh
set -eu
cd "${0:A:h:h}"

Scripts/prepare-agent.sh
xcrun swift test "$@"
