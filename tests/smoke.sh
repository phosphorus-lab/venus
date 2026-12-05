#!/bin/sh
set -eu
root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
venus=$root/venus
if [ -z "${VITAC:-}" ] && ! command -v vitac >/dev/null 2>&1; then
    VITAC="$root/../vita/target/debug/vitac"
    export VITAC
fi
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$work"
"$venus" new --lib units
"$venus" new --lib geometry
"$venus" new hello
cat > expected.toml <<'TOML'
[project]
name = "hello"
version = "0.0.1"

[target.hello]
source_dir = "src"
entry = "main.vita"
TOML
cmp expected.toml hello/venus.toml
test -f hello/src/main.vita
test -f units/src/lib.vita
(cd units && "$venus" check)
# A library chooses its source directory independently of its consumer.
mv units/src "units/unit sources"
sed -i 's/source_dir = "src"/source_dir = "unit sources"/' units/venus.toml
cat >> geometry/venus.toml <<'TOML'

[dependencies]
units = "../units"
TOML
cat > geometry/src/lib.vita <<'VITA'
#units;
@fn area(a: i32, b: i32) { units::identity(a * b) }
VITA
cd hello
"$venus" add ../geometry
cp venus.toml before.toml
if "$venus" add ../geometry; then exit 1; fi
cmp before.toml venus.toml
cat > src/main.vita <<'VITA'
#geometry;
#stdlib::io;
fn main() { io::writeln(geometry::area(6, 7)); }
VITA
"$venus" check
test "$("$venus" run)" = 42
printf '\n[target.inspect]\nsource_dir = "tools"\nentry = "inspect.vita"\n' >> venus.toml
mkdir tools
printf '%s\n' '#geometry; geometry::area(3, 4)' > tools/inspect.vita
(cd tools && test "$("$venus" run inspect --release)" = 12)
test -x build/release/inspect
cat > tools/inspect.vita <<'VITA'
#stdlib::{process, io};
fn main() {
    io::writeln(process::argc());
    io::writeln(process::arg(1));
    io::writeln(process::arg(2) == "");
    process::exit(17);
}
VITA
status=0
"$venus" run inspect -- "two words" "" > forwarded || status=$?
test "$status" = 17
printf '%s\n' 3 "two words" true > expected
cmp expected forwarded
printf '%s\n' 'this is not valid Vita' > src/main.vita
if "$venus" build; then exit 1; fi
test "$(build/debug/hello)" = 42
cd "$work"
mkdir legacy
cat > legacy/venus.toml <<'TOML'
[project]
name = "legacy"

[target.legacy]
entry = "main.vita"
TOML
printf '%s\n' '21 * 2' > legacy/main.vita
(cd legacy && test "$("$venus" run)" = 42)
printf '%s\n' "Venus smoke tests passed"
