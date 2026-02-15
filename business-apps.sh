#!/usr/bin/env bash
#
# Intune macOS Business Apps Installer
# Runs as the logged-in user — installs business application casks via Homebrew bundle.
# Re-entrant: safe to run multiple times.

set -euo pipefail

# ========== Logging Setup ==========
# This script runs as the logged-in user, so we log to ~/Library/Logs
# (the macOS-standard user log location) instead of /var/log/intune
# which is only writable by root.
LOG_DIR="$HOME/Library/Logs/intune"
mkdir -p "$LOG_DIR"
LOG_FILE="${LOG_DIR}/business-apps.log"

# Redirect stdout & stderr through tee so every line hits both
# the console (fd 1/2 as Intune sees them) and the log file.
exec > >(tee -a "$LOG_FILE") 2>&1

log() { echo "[$(date -u +'%Y-%m-%dT%H:%M:%SZ')] $*"; }

# Trap: log the exit status no matter how the script ends
trap 'EXIT_CODE=$?; log "=== Script exiting with code $EXIT_CODE ==="; exit $EXIT_CODE' EXIT

log "=== Business apps install script started ==="
log "Script PID: $$"
log "Running as user: $(whoami) (UID $(id -u))"
log "macOS version: $(/usr/bin/sw_vers -productVersion) build $(/usr/bin/sw_vers -buildVersion)"
log "Architecture: $(uname -m)"
log "Date (local): $(date)"

# ========== Identify the Console User ==========
# This script runs as the logged-in user via Intune. During initial
# enrollment, it may be invoked as _mbsetupuser before the real user
# has signed in.
CURRENT_USER=$(whoami)
if [[ "$CURRENT_USER" == "_mbsetupuser" ]]; then
    log "Console user is _mbsetupuser — device is still being configured by Intune. Exiting."
    exit 1
fi

# ========== Locate Homebrew ==========
# Locate brew explicitly (Intune PATH can be minimal)
BREW=""
for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
  if [[ -x "$b" ]]; then
    BREW="$b"
    break
  fi
done

if [[ -z "$BREW" ]]; then
  log "Homebrew not found yet. Exiting 1 so Intune can retry or rerun on schedule."
  exit 1
fi

ARCH="$(uname -m)"
OS_MAJOR="$(/usr/bin/sw_vers -productVersion | awk -F. '{print $1}')"

# Path to your Brewfile (could also curl from a hosted repo instead)
BREWFILE="$HOME/.config/homebrew/Brewfile.businessapps"
mkdir -p "$(dirname "$BREWFILE")"

cat > "$BREWFILE" <<'EOF'
cask_args appdir: "~/Applications"

cask "claude"
cask "google-chrome"
cask "slack"
cask "loom"
cask "rectangle"
cask "yubico-authenticator"
cask "chatgpt"
cask "chatgpt-atlas"
EOF

# Gate casks that won't install everywhere
SKIP=()

# chatgpt requires macOS >= 14 AND arm64
if [[ "$OS_MAJOR" -lt 14 || "$ARCH" != "arm64" ]]; then
  SKIP+=("chatgpt")
fi

# chatgpt-atlas requires macOS >= 14 AND arm64
if [[ "$OS_MAJOR" -lt 14 || "$ARCH" != "arm64" ]]; then
  SKIP+=("chatgpt-atlas")
fi

# Tell brew bundle to skip these casks
export HOMEBREW_BUNDLE_CASK_SKIP="${SKIP[*]:-}"

# Suppress the macOS "downloaded from the Internet" Gatekeeper dialog
# by preventing Homebrew from setting the quarantine extended attribute.
export HOMEBREW_CASK_OPTS="--no-quarantine"

log "Running brew bundle install (skipping: ${HOMEBREW_BUNDLE_CASK_SKIP:-none})"
"$BREW" bundle install --file "$BREWFILE" --no-upgrade --verbose

log "Business apps install completed successfully."
exit 0
