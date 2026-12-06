#!/bin/sh
# Run with a packaged binary and its adjacent .sha256 file.
set -eu
asset=$(realpath "$1")
source_root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
mkdir "$scratch/mocks" "$scratch/assets"
name=venus-x86_64-unknown-linux-gnu
cp "$asset" "$scratch/assets/$name"
cp "$asset.sha256" "$scratch/assets/$name.sha256"
# Serve the packaged bytes through the exact release URLs used by install.sh.
cat > "$scratch/mocks/curl" <<'MOCK'
#!/bin/sh
set -eu
while [ "$#" -gt 3 ]; do shift; done
case "$1" in
    "https://github.com/phosphorus-lab/venus/releases/latest/download/"* | \
    "https://github.com/phosphorus-lab/venus/releases/download/v1.2.3/"* | \
    "https://github.com/phosphorus-lab/venus/releases/download/v1.2.3-beta.1/"* | \
    "https://github.com/phosphorus-lab/venus/releases/download/nightly-20261207-1234abcd/"*) ;;
    *) exit 1 ;;
esac
test "$2" = -o
cp "$ASSETS/${1##*/}" "$3"
MOCK
chmod +x "$scratch/mocks/curl"
export ASSETS="$scratch/assets" PATH="$scratch/mocks:$PATH" VENUS_INSTALL_ROOT="$scratch/prefix with spaces"
for release in latest v1.2.3 v1.2.3-beta.1 nightly-20261207-1234abcd; do
    TMPDIR="$scratch/unavailable" VENUS_RELEASE=$release sh "$source_root/install.sh"
done
installed="$VENUS_INSTALL_ROOT/bin/venus"
cmp "$installed" "$asset"
cd "$scratch"
"$installed" new hello-venus
cd hello-venus
test "$("$installed" run)" = 'Hello from hello-venus!'

printf 'damaged' >> "$ASSETS/$name"
if VENUS_RELEASE=latest sh "$source_root/install.sh"; then
    echo "Installer accepted damaged release asset" >&2
    exit 1
fi
cmp "$installed" "$asset"
