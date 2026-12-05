#!/bin/sh
set -eu
cd "$(dirname "$0")"
if [ -z "${VITAC:-}" ]; then
    if command -v vitac >/dev/null 2>&1; then
        VITAC=vitac
    else
        VITAC=../vita/target/debug/vitac
    fi
fi
work=$(mktemp -d ./.bootstrap.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
"$VITAC" run planets/project/src/bootstrap.vita
"$VITAC" -O2 src/main.vita -o "$work/venus"
mv -- "$work/venus" venus
