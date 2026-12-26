#!/bin/sh
set -eu
root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
venus=$root/venus
real_formatter=${VITAFMT:-}
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$work"
# Use a small formatter fixture to verify the Venus invocation independently
# of whether the bootstrap compiler distribution already includes vitafmt.
mkdir bin
export FMT_TRACE="$work/trace"
cat > bin/vitafmt <<'SH'
#!/bin/sh
set -eu
mode=$1
shift
status=0
case "$mode" in --check|--write) ;; *) exit 2 ;; esac
for source do
    printf '%s\t%s\n' "$mode" "$source" >> "$FMT_TRACE"
    if grep -q UNFORMATTED "$source"; then
        if [ "$mode" = --write ]; then
            sed -i 's/UNFORMATTED/FORMATTED/' "$source"
        else
            status=1
        fi
    fi
done
exit "$status"
SH
chmod +x bin/vitafmt
export VITAFMT="$work/bin/vitafmt"
"$venus" new app
cd app
mkdir -p 'tool sources' src/local src/.hidden build
cat >> venus.toml <<'TOML'

[target.shared]
source_dir = "src"
entry = "main.vita"

[target.inspect]
source_dir = "tool sources"
entry = "inspect.vita"
TOML
for source in src/main.vita src/local/helper.vita 'tool sources/inspect.vita' src/.hidden/private.vita build/output.vita; do
    printf '%s\n' UNFORMATTED > "$source"
done
"$venus" new --lib src/dependency
printf '%s\n' UNFORMATTED > src/dependency/src/lib.vita
printf '%s\n' UNFORMATTED > "$work/external.vita"
ln -s "$work/external.vita" src/external.vita
cp venus.toml "$work/manifest"
if "$venus" fmt --check; then exit 1; fi
# Check mode visits all declared sources exactly once and preserves the bytes.
test "$(wc -l < "$FMT_TRACE")" = 3
grep -Fx UNFORMATTED src/main.vita
grep -Fx UNFORMATTED 'tool sources/inspect.vita'
: > "$FMT_TRACE"
"$venus" fmt inspect
test "$(wc -l < "$FMT_TRACE")" = 1
grep -Fx FORMATTED 'tool sources/inspect.vita'
grep -Fx UNFORMATTED src/main.vita
# PATH lookup and default write mode format all remaining declared sources.
unset VITAFMT
export PATH="$work/bin:$PATH"
"$venus" fmt
"$venus" fmt --check
for source in src/main.vita src/local/helper.vita 'tool sources/inspect.vita'; do
    grep -Fx FORMATTED "$source"
done
for source in src/.hidden/private.vita build/output.vita src/dependency/src/lib.vita "$work/external.vita"; do
    grep -Fx UNFORMATTED "$source"
done
cmp venus.toml "$work/manifest"
if "$venus" fmt missing; then exit 1; fi
if "$venus" fmt --check --check; then exit 1; fi
# An entry symlink cannot make an outside source directory part of the project.
mkdir "$work/outside"
ln -s "$work/app/src/main.vita" "$work/outside/main.vita"
printf '%s\n' UNFORMATTED > "$work/outside/external.vita"
cat >> venus.toml <<'TOML'

[target.escape]
source_dir = "../outside"
entry = "main.vita"
TOML
if "$venus" fmt escape; then exit 1; fi
grep -Fx UNFORMATTED "$work/outside/external.vita"
# Workspace-only root selection matches the member aliases.
cd "$work"
mkdir workspace
cd workspace
"$venus" new one
"$venus" new --lib two
cat > venus.toml <<'TOML'
[workspace.members]
first = "one"
second = "two"
TOML
printf '%s\n' UNFORMATTED > one/src/main.vita
printf '%s\n' UNFORMATTED > two/src/lib.vita
if "$venus" fmt second --check; then exit 1; fi
"$venus" fmt second
grep -Fx FORMATTED two/src/lib.vita
grep -Fx UNFORMATTED one/src/main.vita
"$venus" fmt
"$venus" fmt --check
grep -Fx FORMATTED one/src/main.vita
cd two
printf '%s\n' UNFORMATTED > src/lib.vita
"$venus" fmt two
grep -Fx FORMATTED src/lib.vita
# The release workflow also exercises the actual self-hosted Vita formatter.
if [ -n "$real_formatter" ]; then
    cd "$work"
    "$venus" new actual-formatter
    cd actual-formatter
    printf '%s\n' 'fn main(){print(42);}' > src/main.vita
    cp src/main.vita "$work/unformatted"
    export VITAFMT="$real_formatter"
    if "$venus" fmt --check; then exit 1; fi
    cmp src/main.vita "$work/unformatted"
    "$venus" fmt
    "$venus" fmt --check
    grep -Fx 'fn main() {' src/main.vita
    test "$("$venus" run --release)" = 42
fi
printf '%s\n' 'Venus formatter tests passed'
