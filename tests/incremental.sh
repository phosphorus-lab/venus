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
"$venus" new app
"$venus" new --lib math
"$venus" new --lib units
cat >> app/venus.toml <<'TOML'

[dependencies]
math = "../math"
units = "../units"
TOML
# An explicit entry filename is optional for a library with src/lib.vita.
if grep -q '^entry = ' math/venus.toml; then exit 1; fi
printf '%s\n' '@fn add(x: i32) -> i32 { x + 1 }' > math/src/lib.vita
printf '%s\n' '@fn double(x: i32) -> i32 { x + x }' > units/src/lib.vita
cat > app/src/main.vita <<'VITA'
#math;
#units;
#stdlib::io;
fn main() { io::writeln(math::add(units::double(5))); }
VITA
mkdir bin
REAL_CLANG=$(command -v clang)
BUILD_TRACE="$work/build.log"
export REAL_CLANG BUILD_TRACE
cat > bin/clang <<'SH'
#!/bin/sh
for arg do
    case "$arg" in
        --version|-print-prog-name=*|-print-file-name=*) exec "$REAL_CLANG" "$@" ;;
        -c) echo object >> "$BUILD_TRACE"; exec "$REAL_CLANG" "$@" ;;
    esac
done
echo link >> "$BUILD_TRACE"
exec "$REAL_CLANG" "$@"
SH
chmod +x bin/clang
PATH="$work/bin:$PATH"
export PATH
cd app
for mode in debug release; do
    set --
    if [ "$mode" = release ]; then set -- --release; fi
    printf '%s\n' '@fn add(x: i32) -> i32 { x + 1 }' > ../math/src/lib.vita
    exe=$("$venus" build "$@")
    test "$("$exe")" = 11
    : > "$BUILD_TRACE"
    "$venus" build "$@" > /dev/null
    test ! -s "$BUILD_TRACE"
    printf '%s\n' '// new implementation' '@fn add(x: i32) -> i32 { x + 2 }' > ../math/src/lib.vita
    "$venus" build "$@" > /dev/null
    test "$("$exe")" = 12
    test "$(cat "$BUILD_TRACE")" = "$(printf 'object\nlink')"
done
cd ../math
obj=$("$venus" build)
test "$obj" = "$PWD/build/debug/math.o"
if nm -g --defined-only "$obj" | grep -E ' T main$'; then exit 1; fi
: > "$BUILD_TRACE"
"$venus" build > /dev/null
test ! -s "$BUILD_TRACE"
if "$venus" run; then exit 1; fi
printf '%s\n' "Incremental planet builds passed"
