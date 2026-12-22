#!/usr/bin/env bash
# Regression test for issue #21.
#
# README.md states the native test suite's size in two places:
#   - line 21 (alt text on the 03-test.png screenshot): "all N native
#     tests passing"
#   - line 167 (prose below "More views"): "runs N plan scenarios"
#
# Both numbers are supposed to describe the same thing: the number of
# `run` blocks in tests/vpc.tftest.hcl. They had drifted to a stale "16"
# while the suite actually grew (first to 17, now to 18) as later commits
# added more `run` blocks without updating the README. This test counts
# the real `run` blocks and asserts both README mentions match that
# count, so it stays correct regardless of how many tests are added in
# the future -- it does not hardcode any particular number.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readme="$repo_root/README.md"
tftest="$repo_root/tests/vpc.tftest.hcl"

fail() { echo "FAIL: $1" >&2; exit 1; }

[ -f "$readme" ] || fail "README.md not found at $readme"
[ -f "$tftest" ] || fail "tests/vpc.tftest.hcl not found at $tftest"

actual_count="$(grep -c '^run "' "$tftest")"
[ "$actual_count" -gt 0 ] || fail "found no \`run\` blocks in tests/vpc.tftest.hcl; grep pattern may be wrong."

python3 -I - "$readme" "$actual_count" << 'PYEOF'
import re
import sys

readme_path, actual_count = sys.argv[1], int(sys.argv[2])
text = re.sub(r"\s+", " ", open(readme_path).read())

caption_match = re.search(r"all (\d+) native tests passing", text)
prose_match = re.search(r"runs (\d+) plan scenarios", text)

if not caption_match:
    sys.exit("FAIL: README.md no longer has an 'all N native tests passing' screenshot caption to check.")
if not prose_match:
    sys.exit("FAIL: README.md no longer has a 'runs N plan scenarios' sentence to check.")

caption_count = int(caption_match.group(1))
prose_count = int(prose_match.group(1))

print(f"actual run blocks in tests/vpc.tftest.hcl: {actual_count}")
print(f"README screenshot caption claims: {caption_count}")
print(f"README prose sentence claims: {prose_count}")

ok = True
if caption_count != actual_count:
    print(f"MISMATCH: README.md's screenshot caption says 'all {caption_count} native tests passing' "
          f"but tests/vpc.tftest.hcl has {actual_count} run blocks.", file=sys.stderr)
    ok = False
if prose_count != actual_count:
    print(f"MISMATCH: README.md's prose says 'runs {prose_count} plan scenarios' "
          f"but tests/vpc.tftest.hcl has {actual_count} run blocks.", file=sys.stderr)
    ok = False

if not ok:
    sys.exit("FAIL: README.md's test-count claims do not match the actual number of run blocks in tests/vpc.tftest.hcl.")

print(f"PASS: both README.md test-count mentions match the {actual_count} run blocks in tests/vpc.tftest.hcl")
PYEOF
