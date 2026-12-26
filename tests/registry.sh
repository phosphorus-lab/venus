#!/bin/sh
set -eu
root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
venus=$root/venus
work=$(mktemp -d)
server_pid=
trap 'if [ -n "$server_pid" ]; then kill "$server_pid" 2>/dev/null || true; fi; rm -rf -- "$work"' EXIT
export VENUS_REGISTRY="$work/registry"
cd "$work"

"$venus" new --lib units
sed -i '/^name =/a namespace = "math"' units/venus.toml
printf '%s\n' '@fn double(value: i32) -> i32 { value + value }' > units/src/lib.vita
(
    cd units
    "$venus" publish
    if "$venus" publish > "$work/error" 2>&1; then exit 1; fi
    grep -F 'already published' "$work/error"
)
# A published planet cannot depend on unpublished local checkout paths.
"$venus" new --lib geometry
(
    cd geometry
    cp venus.toml original
    "$venus" add ../units
    if "$venus" publish > "$work/error" 2>&1; then exit 1; fi
    grep -F 'pin every dependency' "$work/error"
    mv original venus.toml
    "$venus" add math/units@0.0.1
    cat > src/lib.vita <<'VITA'
#math::units;
@fn value(x: i32) -> i32 { units::double(x) + 2 }
VITA
    "$venus" publish
    grep -E '^units = "\.venus/registry/math/units/0\.0\.1/[0-9a-f]{64}"$' venus.toml
)
# A different registry directory receives identical bytes for the same input.
(
    cd geometry
    VENUS_REGISTRY="$work/second" "$venus" publish
    cmp "$VENUS_REGISTRY/_/geometry/0.0.1/planet.bundle" "$work/second/_/geometry/0.0.1/planet.bundle"
)
"$venus" new app
cd app
cp venus.toml "$work/before"
if "$venus" add absent@0.0.1 > "$work/error" 2>&1; then exit 1; fi
cmp venus.toml "$work/before"
"$venus" add geometry@0.0.1
cat > src/main.vita <<'VITA'
#geometry;
#stdlib::io;
fn main() { io::writeln(geometry::value(20)); }
VITA
cp venus.toml "$work/pinned"
test "$("$venus" run)" = 42
# Existing manifests alone reconstruct a complete graph, even on a fresh checkout.
rm -rf .venus
"$venus" fetch &
first_fetch=$!
"$venus" fetch &
second_fetch=$!
wait "$first_fetch"
wait "$second_fetch"
cmp venus.toml "$work/pinned"
test "$("$venus" run)" = 42
# The compiler can resolve ordinary paths after fetch.
"${VITAC:-vitac}" check src/main.vita
# Cached planets remain usable if the configured registry is unavailable.
mv "$VENUS_REGISTRY" "$work/offline"
test "$("$venus" run)" = 42
mv "$work/offline" "$VENUS_REGISTRY"
# A tampered cached source is rejected, as is a changed registry artifact.
planet=$(find .venus/registry/_/geometry/0.0.1 -mindepth 3 -maxdepth 3 -path '*/src/lib.vita' -print | head -n1)
printf '\n// tampered\n' >> "$planet"
if "$venus" check > "$work/error" 2>&1; then exit 1; fi
grep -F 'cache content mismatch' "$work/error"
rm -rf .venus
bundle="$VENUS_REGISTRY/_/geometry/0.0.1/planet.bundle"
cp "$bundle" "$work/bundle"
printf '\n' >> "$bundle"
if "$venus" fetch > "$work/error" 2>&1; then exit 1; fi
grep -F 'checksum mismatch' "$work/error"
mv "$work/bundle" "$bundle"
# HTTP registries use the identical layout and pin verification.
python3 - "$VENUS_REGISTRY" "$work/port" <<'PY' &
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import sys
handler = partial(SimpleHTTPRequestHandler, directory=sys.argv[1])
with ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
    Path(sys.argv[2]).write_text(str(server.server_port))
    server.serve_forever()
PY
server_pid=$!
tries=0
while [ ! -s "$work/port" ]; do
    tries=$((tries + 1))
    [ "$tries" -lt 100 ] || exit 1
    sleep .05
done
export VENUS_REGISTRY="http://127.0.0.1:$(cat "$work/port")"
"$venus" fetch
test "$("$venus" run)" = 42
(
    cd "$work"
    "$venus" new static-range
    cd static-range
    "$venus" add 'geometry@0.*'
    grep -F '/_/geometry/0.0.1/' venus.toml
)
# Invalid identity and traversal paths cannot be installed.
export VENUS_REGISTRY="$work/registry"
mkdir -p "$VENUS_REGISTRY/_/wrong/0.0.1"
cp "$bundle" "$VENUS_REGISTRY/_/wrong/0.0.1/planet.bundle"
if "$venus" add wrong@0.0.1 > "$work/error" 2>&1; then exit 1; fi
grep -F 'identity does not match' "$work/error"
mkdir -p "$VENUS_REGISTRY/_/escape/0.0.1"
printf 'venus-planet-v1\n../escaped\t6869\n' > "$VENUS_REGISTRY/_/escape/0.0.1/planet.bundle"
if "$venus" add escape@0.0.1 > "$work/error" 2>&1; then exit 1; fi
grep -F 'unsafe planet bundle path' "$work/error"
test ! -e "$work/escaped"
cmp venus.toml "$work/pinned"
# The workspace root can restore dependencies for its listed members.
mkdir "$work/workspace"
cd "$work/workspace"
"$venus" new member
cat > venus.toml <<'TOML'
[workspace.members]
member = "member"
TOML
cp "$work/pinned" member/venus.toml
sed -i 's/name = "app"/name = "member"/; s/target.app/target.member/' member/venus.toml
cp "$work/app/src/main.vita" member/src/main.vita
"$venus" fetch
test "$("$venus" run member)" = 42
printf '%s\n' 'Venus registry tests passed'
