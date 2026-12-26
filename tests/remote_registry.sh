#!/bin/sh
set -eu
root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
venus=$root/venus
server=$root/venus-registry
work=$(mktemp -d)
pid=
trap 'if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi; rm -rf -- "$work"' EXIT
export VENUS_REGISTRY_TOKEN='0123456789abcdef0123456789abcdef0123456789abcdef'
"$server" --directory "$work/registry" --port 0 > "$work/server.log" 2>&1 &
pid=$!
tries=0
while ! grep -q '^Listening ' "$work/server.log"; do
    tries=$((tries + 1))
    [ "$tries" -lt 100 ] || { cat "$work/server.log"; exit 1; }
    sleep .05
done
export VENUS_REGISTRY="http://127.0.0.1:$(sed -n 's/^Listening .*://p' "$work/server.log")"
cd "$work"
"$venus" new --lib units
sed -i '/^name =/a namespace = "math"' units/venus.toml
printf '%s\n' '@fn double(x: i32) -> i32 { x + x }' > units/src/lib.vita
# This auxiliary file makes uploads span more than one network receive.
python3 - <<'PY'
from pathlib import Path
Path("units/notes.txt").write_text("test registry publication\n" * 5000)
PY
# The publication token must be in a private header file, never in curl argv.
mkdir "$work/bin"
export REAL_CURL=$(command -v curl)
cat > "$work/bin/curl" <<'SH'
#!/bin/sh
set -eu
for argument do
    case "$argument" in
        *"$VENUS_REGISTRY_TOKEN"*) exit 97 ;;
        @*/headers) test "$(stat -c %a "$(dirname "${argument#@}")")" = 700 ;;
    esac
done
exec "$REAL_CURL" "$@"
SH
chmod +x "$work/bin/curl"
export PATH="$work/bin:$PATH"
(
    cd units
    for version in 0.0.1 0.0.2 0.2.0 0.2.9 0.3.0 1.0.0 1.2.0 1.10.0 1.10.0+alpha 1.10.0+zeta 2.0.0-beta.2 2.0.0-beta.10 2.0.0-rc.1 2.1.0-beta.1; do
        sed -i "s/^version = .*/version = \"$version\"/" venus.toml
        "$venus" publish
    done
    if "$venus" publish > "$work/error" 2>&1; then exit 1; fi
    grep -F 'registry rejected publication' "$work/error"
    for invalid in 01.0.0 1.2.3-01 1.2.3+; do
        sed -i "s/^version = .*/version = \"$invalid\"/" venus.toml
        if "$venus" publish > "$work/error" 2>&1; then exit 1; fi
        grep -F 'invalid planet identity' "$work/error"
    done
)
# The selector is independent of the order in which versions were published.
choose() {
    directory=$1
    range=$2
    expected=$3
    "$venus" new "$directory"
    (
        cd "$directory"
        "$venus" add "math/units@$range"
        grep -F "/math/units/$expected/" venus.toml
    )
}
choose caret '^1.0.0' '1.10.0+zeta'
choose caret-partial '^1.2' '1.10.0+zeta'
choose caret-zero '^0.2.0' '0.2.9'
choose caret-zero-patch '^0.0.1' '0.0.1'
choose tilde '~1.2.0' '1.2.0'
choose tilde-partial '~1.2' '1.2.0'
choose hyphen '1.0 - 1.2' '1.2.0'
choose compare '>=1.0.0,<1.10.0' '1.2.0'
choose wildcard '1.*' '1.10.0+zeta'
choose partial '1.2' '1.2.0'
choose alternatives '0.* || ~1.2.0' '1.2.0'
choose pre '^2.0.0-beta.2' '2.0.0-rc.1'
choose pre-order '>=2.0.0-beta.2 <2.0.0-rc.1' '2.0.0-beta.10'
choose exact '1.10.0+alpha' '1.10.0+alpha'
choose exact-pre '2.0.0-beta.10' '2.0.0-beta.10'
choose latest '*' '1.10.0+zeta'
VENUS_REGISTRY="$work/registry" choose local '^1.0.0' '1.10.0+zeta'
grep -Fx '2.0.0-beta.10' "$work/registry/math/units/versions"
"$venus" new unavailable
(
    cd unavailable
    cp venus.toml before
    if "$venus" add 'math/units@2.*' > "$work/error" 2>&1; then exit 1; fi
    grep -F 'no published version' "$work/error"
    if "$venus" add 'math/units@^1.x.2' > "$work/error" 2>&1; then exit 1; fi
    grep -F 'invalid semantic version range' "$work/error"
    cmp before venus.toml
)
# A range is resolved only at add time. Future fetches honor its exact pin.
cd caret
cp venus.toml "$work/pin"
cat > src/main.vita <<'VITA'
#math::units;
#stdlib::io;
fn main() { io::writeln(units::double(21)); }
VITA
test "$("$venus" run)" = 42
cd ../units
sed -i 's/^version = .*/version = "1.20.0"/' venus.toml
"$venus" publish
cd ../caret
rm -rf .venus
"$venus" fetch
cmp venus.toml "$work/pin"
test "$("$venus" run)" = 42
cd ..
# Direct protocol tests exercise malformed requests without using a real secret.
python3 - <<'PY'
import os
from pathlib import Path
import socket
from urllib.parse import urlsplit

url = urlsplit(os.environ["VENUS_REGISTRY"])
token = os.environ["VENUS_REGISTRY_TOKEN"].encode()
route = b"/math/units/9.0.0/planet.bundle"
valid_bundle = Path("registry/math/units/1.0.0/planet.bundle").read_bytes()

def request(method, target, headers=(), body=b"", *, split=False):
    with socket.create_connection((url.hostname, url.port), timeout=15) as conn:
        lines = [method + b" " + target + b" HTTP/1.1", b"Host: localhost", *headers]
        raw = b"\r\n".join(lines) + b"\r\n\r\n" + body
        if split:
            for at in range(0, len(raw), 137):
                conn.sendall(raw[at:at+137])
        else:
            conn.sendall(raw)
        conn.shutdown(socket.SHUT_WR)
        result = bytearray()
        try:
            while True:
                chunk = conn.recv(65536)
                if not chunk:
                    break
                result.extend(chunk)
        except ConnectionResetError:
            pass
        return bytes(result)

def status(expected, response):
    assert response.startswith(f"HTTP/1.1 {expected} ".encode()), response[:200]

auth = b"Authorization: Bearer " + token
length = lambda body: b"Content-Length: " + str(len(body)).encode()
status(401, request(b"PUT", route, [length(valid_bundle)]))
status(401, request(b"PUT", route, [b"Authorization: Bearer incorrect", length(valid_bundle)]))
status(411, request(b"PUT", route, [auth]))
status(413, request(b"PUT", route, [auth, b"Content-Length: 8388609"]))
status(400, request(b"PUT", route, [auth, b"Content-Length: 0", b"content-length: 0"]))
status(400, request(b"PUT", route, [auth, b"Transfer-Encoding: chunked"]))
status(400, request(b"PUT", route, [auth, b"Content-Length: 100"], b"truncated"))
status(431, request(b"GET", route, [b"X-Large: " + b"a" * 18000]))
status(404, request(b"GET", b"/math/../1.0.0/planet.bundle"))
status(404, request(b"GET", b"/math/units/%2e%2e/planet.bundle"))
status(422, request(b"PUT", route, [auth, length(valid_bundle)], valid_bundle, split=True))
malformed = b"venus-planet-v1\n../escaped\t6869\n"
status(422, request(b"PUT", route, [auth, length(malformed)], malformed))
assert not Path("registry/math/units/9.0.0").exists()
assert not Path("escaped").exists()
status(409, request(b"PUT", b"/math/units/1.0.0/planet.bundle", [auth, length(valid_bundle)]))
response = request(b"GET", b"/math/units/1.0.0/planet.bundle")
status(200, response)
assert response.split(b"\r\n\r\n", 1)[1] == valid_bundle
assert token not in response
PY
# The service survives malformed requests and keeps the index available.
kill -0 "$pid"
if grep -F "$VENUS_REGISTRY_TOKEN" "$work/server.log" "$work/error"; then exit 1; fi
printf '%s\n' 'Remote Venus registry tests passed'
