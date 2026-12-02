#!/bin/bash
# Sets up automatic OpenTubeX builds on this Mac; see README.md.
#   _scripts/macos-auto-update/install.sh [--branch NAME] [--repo URL] [--upstream URL] [--upstream-branch NAME]
#                                         [--no-upstream] [--interval SECONDS] [--no-schedule] [--no-run]
# By default it builds the `development` branch of the repository this checkout was cloned from, once a day, after
# merging the official repository's `development` branch into it.
#   _scripts/macos-auto-update/install.sh --uninstall
# stops the schedule and removes the script and its build clone. The installed app stays.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
CHECKOUT=$(cd "$HERE/../.." && pwd)
STATE_DIR="$HOME/.local/share/opentubex-updater"
SCRIPT="$HOME/.local/bin/opentubex-update"
LABEL="local.opentubex.update"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/opentubex-update.log"
DOMAIN="gui/$(id -u)"

REPO_URL=""
BRANCH="development"
UPSTREAM_URL=""
UPSTREAM_BRANCH="development"
MERGE_UPSTREAM=1
INTERVAL=86400
SCHEDULE=1
RUN=1

while [ $# -gt 0 ]; do
  case "$1" in
    --branch) BRANCH="$2"; shift 2 ;;
    --repo) REPO_URL="$2"; shift 2 ;;
    --upstream) UPSTREAM_URL="$2"; shift 2 ;;
    --upstream-branch) UPSTREAM_BRANCH="$2"; shift 2 ;;
    --no-upstream) MERGE_UPSTREAM=0; shift ;;
    --interval) INTERVAL="$2"; shift 2 ;;
    --no-schedule) SCHEDULE=0; shift ;;
    --no-run) RUN=0; shift ;;
    --uninstall)
      launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
      rm -f "$PLIST" "$SCRIPT"
      rm -rf "$STATE_DIR"
      echo "Removed the automatic updates. /Applications/OpenTubeX.app and $LOG were kept."
      exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

if [ "$(uname)" != "Darwin" ]; then
  echo "This script sets up macOS builds only." >&2
  exit 1
fi

export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/share/pnpm:$PATH"
missing=()
xcode-select -p >/dev/null 2>&1 || missing+=("Xcode Command Line Tools (xcode-select --install)")
command -v git >/dev/null || missing+=("git")
command -v node >/dev/null || missing+=("Node.js (brew install node)")
command -v pnpm >/dev/null || missing+=("pnpm (corepack enable; with a Node.js that lacks corepack, brew install corepack first)")
command -v go >/dev/null || missing+=("Go, which builds a helper of the app (brew install go)")
if [ ${#missing[@]} -gt 0 ]; then
  echo "Install these first:" >&2
  printf '  - %s\n' "${missing[@]}" >&2
  exit 1
fi

if [ -z "$REPO_URL" ]; then
  REPO_URL=$(git -C "$CHECKOUT" remote get-url origin)
fi
PUSH_URL=""
if [ "$MERGE_UPSTREAM" = 1 ]; then
  # The checkout's `upstream` remote, or else the official repository.
  [ -n "$UPSTREAM_URL" ] || UPSTREAM_URL=$(git -C "$CHECKOUT" remote get-url upstream 2>/dev/null || echo "https://github.com/OpenTubeX/OpenTubeX.git")
  # The checkout's push address for origin, such as an SSH alias with the fork owner's key.
  PUSH_URL=$(git -C "$CHECKOUT" remote get-url --push origin)
else
  UPSTREAM_URL=""
fi

mkdir -p "$STATE_DIR" "$(dirname "$SCRIPT")" "$(dirname "$PLIST")" "$(dirname "$LOG")"
install -m 755 "$HERE/opentubex-update.sh" "$SCRIPT"
cat > "$STATE_DIR/config" <<EOF
REPO_URL=$(printf '%q' "$REPO_URL")
BRANCH=$(printf '%q' "$BRANCH")
REFERENCE_CHECKOUT=$(printf '%q' "$CHECKOUT")
UPSTREAM_URL=$(printf '%q' "$UPSTREAM_URL")
UPSTREAM_BRANCH=$(printf '%q' "$UPSTREAM_BRANCH")
PUSH_URL=$(printf '%q' "$PUSH_URL")
EOF
# A different repository or branch needs a fresh clone and a new build.
if [ -d "$STATE_DIR/source/.git" ] &&
   [ "$(git -C "$STATE_DIR/source" remote get-url origin)" != "$REPO_URL" ]; then
  rm -rf "$STATE_DIR/source" "$STATE_DIR/staged" "$STATE_DIR/staged.commit" "$STATE_DIR/installed.commit"
fi
echo "Builds $BRANCH from $REPO_URL with $SCRIPT"
[ -n "$UPSTREAM_URL" ] && echo "Merges $UPSTREAM_BRANCH from $UPSTREAM_URL first and pushes the merge to $PUSH_URL"

launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
if [ "$SCHEDULE" = 1 ]; then
  cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>$SCRIPT</string></array>
  <key>StartInterval</key><integer>$INTERVAL</integer>
  <key>Nice</key><integer>10</integer>
  <key>LowPriorityIO</key><true/>
  <key>ProcessType</key><string>Background</string>
  <key>StandardOutPath</key><string>$LOG</string>
  <key>StandardErrorPath</key><string>$LOG</string>
</dict>
</plist>
EOF
  plutil -lint "$PLIST" >/dev/null
  launchctl bootstrap "$DOMAIN" "$PLIST"
  echo "Checks for a new commit every $INTERVAL seconds; the log is $LOG"
else
  rm -f "$PLIST"
  echo "No schedule; run $SCRIPT to update"
fi

if [ "$RUN" = 1 ]; then
  echo "Building and installing now; this takes a few minutes"
  "$SCRIPT" 2>&1 | tee -a "$LOG"
fi
