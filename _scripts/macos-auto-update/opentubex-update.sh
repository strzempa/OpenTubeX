#!/bin/bash
# Builds the newest OpenTubeX from a Git branch and installs it in /Applications.
# install.sh copies this script to ~/.local/bin/opentubex-update and writes its settings; see README.md.
#   opentubex-update          build and install when the branch has a newer commit
#   opentubex-update --force  rebuild and reinstall even when nothing changed
# The build uses its own clone, so it never touches a working checkout. When OpenTubeX is open, the new build
# waits and is installed by the next run after the app is closed.
# With UPSTREAM_URL set, each run first merges that repository's branch, such as the official development branch,
# into the built branch and sends the merge to PUSH_URL, so the build has both. A conflict skips the merge.
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/share/pnpm:/usr/bin:/bin:/usr/sbin:/sbin"
STATE_DIR="$HOME/.local/share/opentubex-updater"
CONFIG="$STATE_DIR/config"
SOURCE="$STATE_DIR/source"
STAGED="$STATE_DIR/staged/OpenTubeX.app"
INSTALLED="/Applications/OpenTubeX.app"
LOCK="$STATE_DIR/lock.d"

# The settings install.sh writes: REPO_URL, BRANCH and, optionally, REFERENCE_CHECKOUT, a local clone
# whose objects make the first clone faster, and UPSTREAM_URL, UPSTREAM_BRANCH and PUSH_URL for merging.
REPO_URL=""
BRANCH="development"
REFERENCE_CHECKOUT=""
UPSTREAM_URL=""
UPSTREAM_BRANCH="development"
PUSH_URL=""
# shellcheck source=/dev/null
[ -f "$CONFIG" ] && . "$CONFIG"

FORCE=0
[ "${1:-}" = "--force" ] && FORCE=1

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*"; }
notify() { osascript -e "display notification \"$1\" with title \"OpenTubeX\"" >/dev/null 2>&1 || true; }

if [ -z "$REPO_URL" ]; then
  log "No repository is set in $CONFIG; run install.sh from a checkout first"
  exit 1
fi

mkdir -p "$STATE_DIR"
# A lock directory with the owner's PID, so a run that was killed or cut off by a restart doesn't block later runs.
if ! mkdir "$LOCK" 2>/dev/null; then
  owner=$(cat "$LOCK/pid" 2>/dev/null || true)
  if [ -n "$owner" ] && kill -0 "$owner" 2>/dev/null; then
    log "Another update is running"
    exit 0
  fi
  rm -rf "$LOCK"
  mkdir "$LOCK"
fi
echo $$ > "$LOCK/pid"
trap 'rm -rf "$LOCK"' EXIT

app_running() { pgrep -f "$INSTALLED/Contents/MacOS/" >/dev/null; }

install_staged() {
  [ -d "$STAGED" ] || return 0
  if app_running; then
    log "OpenTubeX is open; the new build will be installed after it is closed"
    return 0
  fi
  rm -rf "$INSTALLED.old"
  [ -d "$INSTALLED" ] && mv "$INSTALLED" "$INSTALLED.old"
  if mv "$STAGED" "$INSTALLED"; then
    rm -rf "$INSTALLED.old"
    cp "$STATE_DIR/staged.commit" "$STATE_DIR/installed.commit"
    log "Installed $(cat "$STATE_DIR/installed.commit")"
    notify "Installed the newest build."
  else
    [ -d "$INSTALLED.old" ] && mv "$INSTALLED.old" "$INSTALLED"
    log "Could not install the new build"
    return 1
  fi
}

if [ ! -d "$SOURCE/.git" ]; then
  log "Cloning $BRANCH from $REPO_URL"
  if [ -n "$REFERENCE_CHECKOUT" ] && [ -d "$REFERENCE_CHECKOUT/.git" ]; then
    if ! git clone --reference-if-able "$REFERENCE_CHECKOUT" --dissociate -b "$BRANCH" "$REPO_URL" "$SOURCE"; then
      log "Cloning with the objects of $REFERENCE_CHECKOUT failed; cloning without them"
      rm -rf "$SOURCE"
      git clone -b "$BRANCH" "$REPO_URL" "$SOURCE"
    fi
  else
    git clone -b "$BRANCH" "$REPO_URL" "$SOURCE"
  fi
fi

# Merges the upstream branch into the built one and sends the merge to the fork. Without a push the build
# stays on the fork's commit, so every Mac builds the same commit and nothing is merged twice.
merge_upstream() {
  [ -n "$UPSTREAM_URL" ] || return 0
  if ! git fetch -q "$UPSTREAM_URL" "$UPSTREAM_BRANCH"; then
    log "Could not fetch $UPSTREAM_BRANCH from $UPSTREAM_URL; building without its newest changes"
    return 0
  fi
  local upstream
  upstream=$(git rev-parse FETCH_HEAD)
  git merge-base --is-ancestor "$upstream" "origin/$BRANCH" && return 0
  if ! git config user.name >/dev/null || ! git config user.email >/dev/null; then
    log "Git has no name and email for the merge commit on this Mac (git config --global user.name/user.email); building $BRANCH without $UPSTREAM_BRANCH"
    return 0
  fi

  git reset -q --hard "origin/$BRANCH"
  git clean -qfdx -e node_modules
  if git merge -q --no-edit -m "Merge $UPSTREAM_BRANCH from $UPSTREAM_URL" "$upstream"; then
    if git push -q "${PUSH_URL:-origin}" "HEAD:refs/heads/$BRANCH"; then
      git fetch -q origin "$BRANCH"
      log "Merged $UPSTREAM_BRANCH ${upstream:0:9} and sent it to $BRANCH"
    else
      log "Merged $UPSTREAM_BRANCH ${upstream:0:9} but could not push it to ${PUSH_URL:-origin}; building $BRANCH as it is"
    fi
  else
    git merge --abort 2>/dev/null || true
    log "$UPSTREAM_BRANCH ${upstream:0:9} conflicts with $BRANCH; building $BRANCH without it"
    notify "The newest official changes conflict with $BRANCH. Merge them by hand."
  fi
}

cd "$SOURCE"
git remote set-url origin "$REPO_URL"
git fetch -q origin "$BRANCH"
merge_upstream
LATEST=$(git rev-parse "origin/$BRANCH")
INSTALLED_COMMIT=$(cat "$STATE_DIR/installed.commit" 2>/dev/null || true)
STAGED_COMMIT=$(cat "$STATE_DIR/staged.commit" 2>/dev/null || true)

if [ "$FORCE" = 0 ] && [ "$LATEST" = "$INSTALLED_COMMIT" ] && [ -d "$INSTALLED" ]; then
  log "Up to date at ${LATEST:0:9}"
  exit 0
fi

if [ "$FORCE" = 1 ] || [ "$LATEST" != "$STAGED_COMMIT" ] || [ ! -d "$STAGED" ]; then
  log "Building ${LATEST:0:9}"
  git reset -q --hard "$LATEST"
  git clean -qfdx -e node_modules
  pnpm install --frozen-lockfile
  if [ "$(uname -m)" = "arm64" ]; then pnpm run build:arm64; else pnpm run build:x64; fi
  BUILT=$(ls -d build/mac*/OpenTubeX.app | head -1)
  rm -rf "$(dirname "$STAGED")"
  mkdir -p "$(dirname "$STAGED")"
  ditto "$BUILT" "$STAGED"
  echo "$LATEST" > "$STATE_DIR/staged.commit"
  rm -rf build
fi

install_staged
