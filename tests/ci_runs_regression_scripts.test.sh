#!/usr/bin/env bash
# Regression test for issue #27.
#
# docs/screenshots/03-test.png has gone stale twice now (issue #21, and
# again here): tests/vpc.tftest.hcl keeps growing new `run` blocks, and
# nothing ever forces the committed screenshot (or anything else that
# tests/*.test.sh scripts check) to be regenerated or even noticed. The
# root cause is that .github/workflows/ci.yml only ever invokes
# `terraform fmt`, `terraform init`, `terraform validate` and
# `terraform test` -- it never runs any of the nine regression scripts
# under tests/*.test.sh (daily_report_not_at_root.test.sh,
# examples_complete_required_version.test.sh, flow_logs_retention_days.test.sh,
# null_required_vars.test.sh, readme_screenshot_stale.test.sh,
# readme_test_count.test.sh, required_version.test.sh,
# screenshots_macos_font.test.sh, ci_localstack_apply.test.sh), so none of
# them can ever block a merge, no matter how badly they fail locally.
#
# This test statically locates whichever CI step is meant to run those
# scripts (by looking for a `run:` step whose command text mentions
# "tests/" and ".test.sh") and then actually executes that step's exact
# shell snippet against a synthetic tests/ directory to confirm it (a)
# succeeds when every *.test.sh script in it passes and (b) fails when any
# one of them exits non-zero. It does not assume a particular
# implementation (a for-loop, `find`, `xargs`, ...) -- only that whatever
# CI does, it must actually run the scripts and propagate their failures.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ci_file="$repo_root/.github/workflows/ci.yml"

fail() { echo "FAIL: $1" >&2; exit 1; }

[ -f "$ci_file" ] || fail ".github/workflows/ci.yml not found at $ci_file"

python3_bin="$(command -v python3 || true)"
[ -n "$python3_bin" ] || fail "python3 is not available; cannot inspect .github/workflows/ci.yml."

extractor="$(mktemp)"
cat > "$extractor" <<'PYEOF'
import re
import sys

ci_file = sys.argv[1]
with open(ci_file) as f:
    lines = f.read().splitlines()

def indent_of(line):
    return len(line) - len(line.lstrip(" "))

candidates = []
i = 0
while i < len(lines):
    line = lines[i]
    m = re.match(r'^(\s*)run:\s*(.*)$', line)
    if m:
        step_indent = len(m.group(1))
        value = m.group(2).strip()
        if value in ('|', '>', '|-', '>-', '|+', '>+', ''):
            block = []
            j = i + 1
            while j < len(lines):
                nxt = lines[j]
                if nxt.strip() == '':
                    block.append('')
                    j += 1
                    continue
                if indent_of(nxt) > step_indent:
                    block.append(nxt)
                    j += 1
                else:
                    break
            script = '\n'.join(block)
            i = j
        else:
            if len(value) >= 2 and value[0] == value[-1] and value[0] in ('"', "'"):
                value = value[1:-1]
            script = value
            i += 1
        candidates.append(script)
    else:
        i += 1

hits = [c for c in candidates if 'tests/' in c and '.test.sh' in c]
if not hits:
    sys.exit("NO_CI_STEP_RUNS_TEST_SUITE")

print(hits[0])
PYEOF

script_text="$("$python3_bin" "$extractor" "$ci_file" 2>/dev/null)" && extract_status=0 || extract_status=$?
rm -f "$extractor"

if [ "$extract_status" -ne 0 ]; then
  fail "No step in .github/workflows/ci.yml references tests/*.test.sh. CI only ever runs terraform fmt/init/validate/test; none of the regression scripts under tests/ (daily_report_not_at_root.test.sh, examples_complete_required_version.test.sh, flow_logs_retention_days.test.sh, null_required_vars.test.sh, readme_screenshot_stale.test.sh, readme_test_count.test.sh, required_version.test.sh, screenshots_macos_font.test.sh, ci_localstack_apply.test.sh) can ever block a merge, so defects like the stale docs/screenshots/03-test.png (issue #21, recurring) are never caught automatically."
fi

# Exercise the extracted CI step's exact shell snippet against a synthetic
# tests/ directory to confirm it actually runs *.test.sh scripts and
# propagates their failure, whatever its implementation.
workdir="$(mktemp -d)"
cleanup() { rm -rf "$workdir"; }
trap cleanup EXIT

mkdir -p "$workdir/tests"
cat > "$workdir/tests/aaa_passing.test.sh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat > "$workdir/tests/zzz_passing.test.sh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$workdir/tests/"*.test.sh

step_script="$workdir/ci_step.sh"
printf '%s\n' "$script_text" > "$step_script"

# GitHub Actions runs `run:` steps as `bash --noprofile --norc -eo pipefail
# {script}` by default, so a failing command aborts the step immediately
# even inside a loop. Replicate that here (plain `bash` would not).
if ! ( cd "$workdir" && bash -eo pipefail "$step_script" ) >/tmp/ci-runs-regression-scripts-allpass.log 2>&1; then
  fail "The CI step found in .github/workflows/ci.yml that is meant to run tests/*.test.sh fails even when every script under tests/ passes. Step script was:
$script_text

Output:
$(cat /tmp/ci-runs-regression-scripts-allpass.log)"
fi

cat > "$workdir/tests/mmm_failing.test.sh" <<'EOF'
#!/usr/bin/env bash
echo "synthetic failure injected by ci_runs_regression_scripts.test.sh" >&2
exit 1
EOF
chmod +x "$workdir/tests/mmm_failing.test.sh"

if ( cd "$workdir" && bash -eo pipefail "$step_script" ) >/tmp/ci-runs-regression-scripts-onefail.log 2>&1; then
  fail "The CI step found in .github/workflows/ci.yml that is meant to run tests/*.test.sh exits 0 (success) even though tests/mmm_failing.test.sh in the synthetic tests/ directory exits 1. A real regression script failing would not fail the CI build. Step script was:
$script_text"
fi

echo "PASS: .github/workflows/ci.yml has a step that runs tests/*.test.sh and fails the build when any of them exits non-zero."
