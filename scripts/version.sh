#!/bin/zsh
# Prints the app version: the major.minor in VERSION, then the number of commits on this branch.
#   scripts/version.sh          0.1.57
#   scripts/version.sh --build  57   (CFBundleVersion)
# Every push to main gets a higher number, so releases sort correctly without anyone bumping it.
set -euo pipefail
cd "$(dirname "$0")/.."
count=$(git rev-list --count HEAD 2>/dev/null || echo 0)
if [[ "${1:-}" == "--build" ]]; then
  echo "$count"
else
  echo "$(tr -d '[:space:]' < VERSION).$count"
fi
