#!/bin/sh
set -eu
cd "$(dirname "$0")"
if [ -z "${VITAC:-}" ]; then
    if command -v vitac >/dev/null 2>&1; then
        VITAC=vitac
    else
        for profile in release debug; do
            candidate=../vita/target/$profile/vitac
            if [ -f "$candidate" ] && [ -x "$candidate" ]; then
                VITAC=$candidate
                break
            fi
        done
        if [ -z "${VITAC:-}" ]; then
            echo 'cannot find vitac; set VITAC or add vitac to PATH' >&2
            exit 1
        fi
    fi
fi
work=$(mktemp -d ./.bootstrap.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
"$VITAC" run planets/project/src/bootstrap.vita
"$VITAC" -O2 src/main.vita -o "$work/venus"
mv -- "$work/venus" venus
