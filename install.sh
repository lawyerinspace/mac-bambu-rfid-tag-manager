#!/bin/bash
# One-shot setup for Filament Tags:
#   1. Homebrew          2. Swift toolchain (Xcode command line tools)
#   3. Proxmark3 client  4. Build the app   5. Move it to /Applications
#
# Safe to run more than once — it skips anything already installed.
set -euo pipefail
cd "$(dirname "$0")"

bold() { printf "\n\033[1m%s\033[0m\n" "$1"; }

bold "Filament Tags — setup"

# 1. Homebrew ----------------------------------------------------------------
if ! command -v brew >/dev/null 2>&1; then
  bold "Installing Homebrew…"
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
fi
# Make sure brew is on PATH for the rest of this script (Apple Silicon + Intel).
[ -x /opt/homebrew/bin/brew ] && eval "$(/opt/homebrew/bin/brew shellenv)"
[ -x /usr/local/bin/brew ]   && eval "$(/usr/local/bin/brew shellenv)"
echo "Homebrew: $(command -v brew)"

# 2. Swift toolchain (Xcode command line tools) ------------------------------
if ! command -v swift >/dev/null 2>&1; then
  bold "Installing the Xcode command line tools…"
  xcode-select --install || true
  echo "A system dialog may appear — finish that install, then re-run ./install.sh"
  exit 1
fi
echo "Swift: $(swift --version 2>/dev/null | head -1)"

# 3. Proxmark3 client (Iceman / RRG) -----------------------------------------
if ! command -v proxmark3 >/dev/null 2>&1; then
  bold "Installing the Proxmark3 client…"
  brew install RfidResearchGroup/proxmark3/proxmark3
else
  echo "Proxmark3 client: $(command -v proxmark3)"
fi

# 4. Build the app -----------------------------------------------------------
bold "Building Filament Tags…"
./build-app.sh

# 5. Move the app into /Applications and launch it ---------------------------
bold "Installing to /Applications…"
REPO_DIR="$(pwd -P)"
rm -rf "/Applications/FilamentTags.app"
mv "FilamentTags.app" "/Applications/FilamentTags.app"
open "/Applications/FilamentTags.app"

# 6. The built app is self-contained, so move the downloaded source to the Trash
cd "$HOME"
TRASHED="$HOME/.Trash/$(basename "$REPO_DIR")-$(date +%Y%m%d-%H%M%S)"
if mv "$REPO_DIR" "$TRASHED" 2>/dev/null; then
  echo "Moved the downloaded source to the Trash."
else
  echo "Note: couldn't move the source to the Trash — you can delete $REPO_DIR yourself."
fi

bold "Done — Filament Tags is in your Applications folder."
cat <<'NOTE'

If your Proxmark3 still needs its firmware flashed to match the client
(e.g. the "firmware too big for 256KB" error on a Proxmark3 Easy), connect
the device and run:

    pm3-flash-all

For a non-RDV4 board such as a Proxmark3 Easy, install the generic build first:

    HOMEBREW_PROXMARK3_PLATFORM=PM3GENERIC brew reinstall RfidResearchGroup/proxmark3/proxmark3
    pm3-flash-all
NOTE
