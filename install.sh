#!/usr/bin/env bash
#
# clipscp installer.
#
#   ./install.sh                        install from this checkout
#   curl -fsSL .../install.sh | bash    install from GitHub
#
# Override the destination with CLIPSCP_INSTALL_DIR=/somewhere/bin
#
set -euo pipefail

REPO="jfisbein/clipscp"
RAW_URL="https://raw.githubusercontent.com/$REPO/main/clipscp"

RED=$'\033[0;31m'; GREEN=$'\033[0;32m'; YELLOW=$'\033[0;33m'; OFF=$'\033[0m'
die() { printf '%sError:%s %s\n' "$RED" "$OFF" "$1" >&2; exit 1; }
warn() { printf '%s!%s %s\n' "$YELLOW" "$OFF" "$1"; }
have() { command -v "$1" >/dev/null 2>&1; }

# ---------------------------------------------------------- destination ----

if [[ -n "${CLIPSCP_INSTALL_DIR:-}" ]]; then
    INSTALL_DIR="$CLIPSCP_INSTALL_DIR"
elif [[ -w "/usr/local/bin" ]]; then
    INSTALL_DIR="/usr/local/bin"
else
    INSTALL_DIR="$HOME/.local/bin"
fi
mkdir -p "$INSTALL_DIR" || die "Cannot create $INSTALL_DIR"
[[ -w "$INSTALL_DIR" ]] || die "$INSTALL_DIR is not writable. Try: CLIPSCP_INSTALL_DIR=\$HOME/.local/bin $0"

TARGET="$INSTALL_DIR/clipscp"

# --------------------------------------------------------------- source ----

# Empty when piped from curl (there is no script file on disk to copy).
SRC_DIR=""
if [[ -n "${BASH_SOURCE[0]:-}" && "${BASH_SOURCE[0]}" != "bash" && -f "${BASH_SOURCE[0]}" ]]; then
    SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fi

if [[ -n "$SRC_DIR" && -f "$SRC_DIR/clipscp" ]]; then
    install -m 755 "$SRC_DIR/clipscp" "$TARGET"
    echo "Installed from $SRC_DIR/clipscp"
else
    have curl || die "curl is required to download clipscp"
    tmp="$(mktemp)"
    trap 'rm -f "$tmp"' EXIT
    curl -fsSL "$RAW_URL" -o "$tmp" || die "Download failed: $RAW_URL"
    [[ -s "$tmp" ]] || die "Downloaded an empty file"
    head -n1 "$tmp" | grep -q '^#!' || die "Downloaded file does not look like a script"
    install -m 755 "$tmp" "$TARGET"
    echo "Downloaded from $RAW_URL"
fi

printf '%sclipscp installed at %s%s\n' "$GREEN" "$TARGET" "$OFF"

# --------------------------------------------------------- sanity checks ---

case ":$PATH:" in
    *":$INSTALL_DIR:"*) ;;
    *) warn "$INSTALL_DIR is not in your PATH. Add to ~/.zshrc or ~/.bashrc:"
       echo "    export PATH=\"$INSTALL_DIR:\$PATH\"" ;;
esac

have scp || warn "scp not found - install the OpenSSH client."

if [[ "${OSTYPE:-}" == darwin* ]]; then
    have pngpaste || warn "pngpaste not found (needed for clipboard images): brew install pngpaste"
else
    if ! have xclip && ! have wl-paste && ! have xsel; then
        warn "No clipboard tool found. Install one:"
        echo "    X11:     sudo apt install xclip        # or: sudo dnf install xclip"
        echo "    Wayland: sudo apt install wl-clipboard"
    fi
fi

[[ -n "${CLIPSCP_HOST:-}" ]] || warn "Set a default host, e.g.: echo 'export CLIPSCP_HOST=user@server' >> ~/.zshrc"

echo
echo "Try it:  clipscp --targets"
