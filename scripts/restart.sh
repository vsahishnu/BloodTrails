#!/usr/bin/env bash
# Quits any running BloodTrails and opens it again: the installed copy if there is one, else the last
# build. Pass --build to build first, which also updates the installed copy.
set -euo pipefail
cd "$(dirname "$0")/.."
app=target/BloodTrails.app
[ -d /Applications/BloodTrails.app ] && app=/Applications/BloodTrails.app
if [ "${1:-}" = "--build" ]; then
  if [ "$app" = target/BloodTrails.app ]; then bash scripts/package-mac.sh; else bash scripts/package-mac.sh --install; fi
fi
pkill -x BloodTrails || true
while pgrep -xq BloodTrails; do sleep 0.1; done
open "$app"
