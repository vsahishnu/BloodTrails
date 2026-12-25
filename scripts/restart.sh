#!/usr/bin/env bash
# Quits any running BloodTrails and opens the latest build. Pass --build to build first.
set -euo pipefail
cd "$(dirname "$0")/.."
if [ "${1:-}" = "--build" ]; then bash scripts/package-mac.sh; fi
pkill -x BloodTrails || true
while pgrep -xq BloodTrails; do sleep 0.1; done
open target/BloodTrails.app
