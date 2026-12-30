#!/bin/bash
# Compatibility entry point for older local build instructions. The Xbox
# panel, its WebKit check and the original UI now ship in one DS Control.app.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
exec /bin/bash "$root/scripts/package-app.sh" --local "$@"
