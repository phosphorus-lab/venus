#!/bin/sh
set -eu
root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
venus=$root/venus
if [ -z "${VITAC:-}" ] && ! command -v vitac >/dev/null 2>&1; then
    for profile in release debug; do
        VITAC="$root/../vita/target/$profile/vitac"
        if [ -f "$VITAC" ] && [ -x "$VITAC" ]; then break; fi
    done
    export VITAC
fi
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$work"
# Version belongs to the binary, even outside any project.
version=$(sed -n 's/^version = "\([^"]*\)"$/\1/p' "$root/venus.toml")
for flag in version --version -V; do
    test "$("$venus" "$flag")" = "venus $version"
done
if "$venus" version extra; then exit 1; fi
# Keep package and target spelling on disk, using identifiers at import sites.
"$venus" new name-my-friend
"$venus" new --lib my-tools
"$venus" new --lib my_tools
(
    cd name-my-friend
    grep -Fx 'name = "name-my-friend"' venus.toml
    grep -Fx '[target.name-my-friend]' venus.toml
    "$venus" add ../my-tools
    printf '%s\n' '#my_tools;' 'fn main() { print(my_tools::identity(42)); }' > src/main.vita
    "$venus" check
    "$venus" build name-my-friend --release
    test "$(./build/release/name-my-friend)" = 42
    cp venus.toml before-collision.toml
    if "$venus" add ../my_tools > error 2>&1; then exit 1; fi
    grep -F 'my_tools' error
    cmp before-collision.toml venus.toml
)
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

# Standalone projects resolve direct dependencies through an absolute target directory.
cd "$work/geometry"
printf '\n[build]\ntarget_dir = "%s"\n' "$work/standalone output" >> venus.toml
"$venus" check
test ! -e "$work/standalone output"
(cd src && "${VITAC:-vitac}" check lib.vita --lib)
cd "$work"

# Workspace builds publish library objects in the configured target directory.
mkdir "$work/workspace"
cd "$work/workspace"
"$venus" new --lib math
"$venus" new app
cat > venus.toml <<'TOML'
[build]
target_dir = "out/custom target"
[workspace.members]
numbers = "math"
hello = "app"
TOML
printf '\n[build]\ntarget_dir = "ignored-member-output"\n' >> math/venus.toml
"$venus" check
"$venus" build
test ! -e build
test ! -e "out/custom target/.venus"
test ! -e "out/custom target/incremental"
test -d "out/custom target/debug/incremental"
test -s "out/custom target/debug/numbers.o"
test -x "out/custom target/debug/hello"
test "$(cat "out/custom target/debug/objects.list")" = "$PWD/out/custom target/debug/numbers.o"
test "$("$venus" run hello)" = 'Hello from app!'
"$venus" build numbers --release
test -s "out/custom target/release/numbers.o"
test ! -e "out/custom target/release/hello"
test ! -e "out/custom target/release/objects.list"
if "$venus" build missing; then exit 1; fi

# Resolve an opted-in dependency by its workspace alias at either entry point.
printf '\n[target.inspect]\nsource_dir = "src"\nentry = "main.vita"\n' >> app/venus.toml
cat >> app/venus.toml <<'TOML'

[dependencies]
numbers = {workspace = true} # alias in the workspace manifest
TOML
printf '%s\n' '#numbers; #stdlib::io; io::writeln(numbers::identity(42));' > app/src/main.vita
test "$("$venus" run hello)" = 42
(cd app/src && test "$("$venus" run)" = 42)
mkdir libs
mv math 'libs/new math'
sed -i 's|numbers = "math"|numbers = "libs/new math"|' venus.toml
shared="$PWD/out/custom target"
test "$(cd app/src && "$venus" build)" = "$shared/debug/hello"
test "$("$shared/debug/hello")" = 42
test "$(cd 'libs/new math/src' && "$venus" build --release)" = "$shared/release/numbers.o"
test ! -e app/build && test ! -e 'libs/new math/build' && test ! -e 'libs/new math/ignored-member-output'
test "$(cd app && "$venus" build inspect)" = "$shared/debug/hello--inspect"
test "$(cd app && "$venus" run inspect)" = 42
"$venus" build
test ! -e "$shared/members"

# Both direct compiler calls and Venus ignore stale maps on an older checkout.
mkdir -p app/build/.venus
printf 'invalid old map\n' > app/build/.venus/imports
(cd app/src && "${VITAC:-vitac}" check main.vita)
(cd app/src && "$venus" check)
grep -Fx "invalid old map" app/build/.venus/imports

# Report missing members at the dependency declaration without generating build metadata.
printf '%s\n' 'missing = { workspace = true }' >> app/venus.toml
line=$(wc -l < app/venus.toml | tr -d ' ')
if (cd app && "$venus" check) 2>err; then exit 1; fi
grep -F "app/venus.toml:$line: no member named missing" err
test ! -e "$shared/members"

"$venus" new outsider
test "$(cd outsider && "$venus" build)" = "$PWD/outsider/build/debug/outsider"
printf '\n[dependencies]\nnumbers = { workspace = true }\n' >> outsider/venus.toml
if (cd outsider && "$venus" check) 2>err; then exit 1; fi
grep -F "no enclosing workspace lists this project" err

sed -i 's/workspace = true/workspace = false/' outsider/venus.toml
if (cd outsider && "$venus" check) 2>err; then exit 1; fi
grep -F "expected { workspace = true }" err

# A project can also own a workspace and still build as a direct dependency.
cd "$work"
"$venus" new --lib owner
(cd owner && "$venus" new child)
printf '\n[workspace.members]\nchild = "child"\n' >> owner/venus.toml
printf '\n[target.extra]\nentry = "main.vita"\nsource_dir = "src"\n' >> owner/child/venus.toml
(cd owner && "$venus" build)
test -s owner/build/debug/owner.o
(cd owner/child && "$venus" build extra)
test -x owner/build/debug/child--extra
test ! -e owner/build/members/child/debug
(cd owner && "$venus" new peer)
printf 'peer = "peer"\n' >> owner/venus.toml
printf '\n[target.extra]\nentry = "main.vita"\nsource_dir = "src"\n' >> owner/peer/venus.toml
(cd owner/peer && "$venus" build extra)
test "$("$work/owner/build/debug/child--extra")" = "Hello from child!"
test "$("$work/owner/build/debug/peer--extra")" = "Hello from peer!"

# Clean both profiles from a member, using the configured workspace output.
cd "$work/workspace"
sed -i '/^missing = /d' app/venus.toml
test -x "$shared/debug/hello" && test -s "$shared/release/numbers.o"
if (cd app/src && "$venus" clean hello); then exit 1; fi
touch "$shared/keep.txt"
(cd app/src && "$venus" clean)
test ! -e "$shared/debug" && test ! -e "$shared/release"
test -f "$shared/keep.txt" && test -f app/src/main.vita
test "$("$venus" clean)" = "Nothing to clean"
test "$("$venus" run hello)" = 42

cd "$work/legacy"
"$venus" clean
test ! -e build && test -f main.vita
test "$("$venus" clean)" = "Nothing to clean"
printf '\n[build]\ntarget_dir = "."\n' >> venus.toml
if "$venus" clean; then exit 1; fi
test -f venus.toml && test -f main.vita
printf '%s\n' "Venus smoke tests passed"
