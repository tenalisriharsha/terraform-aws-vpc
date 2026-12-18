#!/usr/bin/env bash
# Regression test for issue #5.
#
# DAILY_REPORT.md at the repo root is a dated build log (it claims
# "11 passed, 0 failed", lists only 4 commits, and says "nothing was
# pushed") that reads as project documentation but goes stale the moment
# the module changes again. The fix is to delete it or move it to
# docs/history/ with a note that it is a historical log, not current
# documentation.
#
# This test asserts the repo root no longer carries that stale build log,
# whichever of the two fixes is chosen: it fails if DAILY_REPORT.md (or any
# case-insensitive variant of that filename) is present as a direct child
# of the repo root.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

fail() { echo "FAIL: $1" >&2; exit 1; }

stale_file=""
for f in "$repo_root"/*; do
  [ -f "$f" ] || continue
  base="$(basename "$f")"
  case "$base" in
    [Dd][Aa][Ii][Ll][Yy]_[Rr][Ee][Pp][Oo][Rr][Tt].[Mm][Dd])
      stale_file="$base"
      break
      ;;
  esac
done

[ -z "$stale_file" ] \
  || fail "$stale_file is still present at the repo root. It is a dated build log (claims '11 passed, 0 failed', lists only 4 commits, says nothing was pushed) that reads as current project documentation but is stale. Delete it or move it to docs/history/ with a note that it is a historical log."

echo "PASS: no stale dated build-log file (DAILY_REPORT.md) is present at the repo root."
