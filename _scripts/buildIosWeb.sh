#!/bin/bash
# Builds the web app into ios/App/App/public before Xcode copies the app's resources, so a build started from
# Xcode always runs the current renderer instead of the one from the last manual `pack:ios`.
# CI and release workflows build the web app themselves. Set OPENTUBEX_SKIP_WEB_BUILD=YES to skip it locally.
set -euo pipefail

if [ -n "${CI:-}" ] || [ "${OPENTUBEX_SKIP_WEB_BUILD:-}" = "YES" ]; then
  echo "Skipping the web build"
  exit 0
fi

# Xcode runs build scripts without the login shell's PATH.
export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/share/pnpm:$PATH"
if ! command -v pnpm >/dev/null; then
  echo "error: pnpm wasn't found; install it or set OPENTUBEX_SKIP_WEB_BUILD=YES to build without the web app" >&2
  exit 1
fi

cd "$PROJECT_DIR/../.."
pnpm run pack:ios
pnpm exec cap copy ios
