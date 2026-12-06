#!/bin/sh
# Install the Venus binary from a GitHub Release.
main() (
    set -eu
    prefix=${VENUS_INSTALL_ROOT:-"$HOME/.local"}
    release=${VENUS_RELEASE:-latest}
    case "$prefix" in
        /*) ;;
        *) echo 'VENUS_INSTALL_ROOT must be an absolute path.' >&2; exit 1 ;;
    esac
    releases=https://github.com/phosphorus-lab/venus/releases
    case "$release" in
        latest) url="$releases/latest/download" ;;
        *[!a-zA-Z0-9._-]*|[!v]*) echo "Invalid Venus release tag: $release" >&2; exit 1 ;;
        *) url="$releases/download/$release" ;;
    esac
    if [ "$(uname -s)" != Linux ] || [ "$(uname -m)" != x86_64 ] ||
        ! getconf GNU_LIBC_VERSION >/dev/null 2>&1; then
        echo 'Venus releases currently support x86-64 GNU/Linux.' >&2
        exit 1
    fi

    asset=venus-x86_64-unknown-linux-gnu
    work=$(mktemp -d "${TMPDIR:-/tmp}/venus-install.XXXXXXXX")
    staged=
    trap 'rm -rf -- "$work"; if [ -n "$staged" ]; then rm -f -- "$staged"; fi' EXIT
    trap 'exit 1' HUP INT TERM
    for file in "$asset" "$asset.sha256"; do
        curl --proto '=https' --proto-redir '=https' -fsSL "$url/$file" -o "$work/$file"
    done
    actual=$(sha256sum < "$work/$asset")
    expected=$(cat "$work/$asset.sha256")
    if [ "$expected" != "${actual%% *}  $asset" ]; then
        echo 'Venus release checksum mismatch.' >&2
        exit 1
    fi
    mkdir -p "$prefix/bin"
    staged=$(mktemp "$prefix/bin/.venus.XXXXXXXX")
    install -m 755 "$work/$asset" "$staged"
    "$staged" --version
    mv -fT -- "$staged" "$prefix/bin/venus"
    staged=
    printf 'Installed %s/bin/venus\n' "$prefix"
    case ":$PATH:" in
        *:"$prefix/bin":*) ;;
        *) printf 'Add %s/bin to PATH to run venus from any directory.\n' "$prefix" ;;
    esac
)
main "$@"
