#!/usr/bin/env sh
# Install the `veyra` helper (Rust side of this shell) without needing Rust.
#
#   ./install.sh                  download the release binary into ~/.local/bin
#   ./install.sh --from-source    cargo build --release instead (needs Rust)
#   ./install.sh --bin-dir DIR    install the binary somewhere else
#   ./install.sh --repo own/name  GitHub slug used for the download
#
# The QML side always execs
#   $repo/veyra/target/release/veyra
# so a downloaded binary is linked there. A later `cargo build --release`
# replaces the symlink with the real file and wins — no QML change, no second
# knob. Nothing needs root, nothing is written outside $HOME.
set -eu

repo_dir=$(cd "$(dirname "$0")" && pwd)
bin_dir=${XDG_BIN_HOME:-$HOME/.local/bin}
repo_slug=${VEYRA_REPO:-}
mode=download

die() { printf 'install.sh: %s\n' "$1" >&2; exit 1; }
say() { printf '%s\n' "$1"; }

while [ $# -gt 0 ]; do
    case $1 in
        --from-source) mode=source ;;
        --bin-dir) [ $# -ge 2 ] || die "--bin-dir needs a value"; bin_dir=$2; shift ;;
        --repo) [ $# -ge 2 ] || die "--repo needs a value"; repo_slug=$2; shift ;;
        -h|--help) sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) die "unknown argument: $1" ;;
    esac
    shift
done

if [ "$mode" = download ] && [ -z "$repo_slug" ]; then
    # Bundle came from a git clone: the origin remote IS the release repo.
    repo_slug=$(git -C "$repo_dir" remote get-url origin 2>/dev/null \
        | sed -e 's#^.*github\.com[:/]##' -e 's#\.git$##' || true)
    [ -n "$repo_slug" ] || die "no git remote found; pass --repo owner/name"
fi

built="$repo_dir/veyra/target/release/veyra"

if [ "$mode" = source ]; then
    command -v cargo >/dev/null 2>&1 || die "--from-source needs cargo (or drop the flag to download)"
    say "building veyra (release)…"
    cargo build --release --manifest-path "$repo_dir/veyra/Cargo.toml"
    src="$built"
    # `veyra` is the launch command now, so the build must also be on PATH.
    install -d "$bin_dir"
    ln -sfn "$built" "$bin_dir/veyra"
else
    case $(uname -m) in
        x86_64|aarch64) arch=$(uname -m) ;;
        *) die "unsupported architecture: $(uname -m) (use --from-source)" ;;
    esac
    asset="veyra-$arch-linux"
    url="https://github.com/$repo_slug/releases/latest/download/$asset"
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT

    say "downloading $url"
    curl -fsSL -o "$tmp/$asset" "$url" \
        || die "download failed (no release asset? use --from-source)"
    if curl -fsSL -o "$tmp/$asset.sha256" "$url.sha256" 2>/dev/null; then
        ( cd "$tmp" && sha256sum -c "$asset.sha256" >/dev/null ) \
            || die "checksum mismatch for $asset"
    else
        say "warning: no $asset.sha256 published, skipping verification" >&2
    fi

    install -d "$bin_dir"
    rm -f "$bin_dir/veyra"
    install -m755 "$tmp/$asset" "$bin_dir/veyra"
    src="$bin_dir/veyra"
fi

# QML execs the repo path: point it at the installed binary.
if [ "$src" != "$built" ]; then
    install -d "$(dirname "$built")"
    ln -sfn "$src" "$built"
fi

# Wallpaper source (services/Wallpapers.qml scans it) and PATH check.
mkdir -p "$HOME/Pictures/Wallpaper"
case ":${PATH:-}:" in
    *":$bin_dir:"*) ;;
    *) say "warning: $bin_dir is not on PATH; add it so \`veyra\` starts the shell" >&2 ;;
esac

say "veyra installed: $src"
say "now start the shell: veyra"
