#!/bin/zsh
set -eu
cd "${0:A:h:h}"

if [[ ! -f Agent/node_modules/.package-lock.json || Agent/package-lock.json -nt Agent/node_modules/.package-lock.json ]]; then
    npm ci --prefix Agent --ignore-scripts --no-audit --no-fund
fi
npm --prefix Agent run build
