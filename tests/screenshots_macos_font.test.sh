#!/usr/bin/env bash
# Regression test for issue #10.
#
# The README's Development section says regenerating docs/screenshots/
# only "requires Pillow". But scripts/screenshots.py's font() helper only
# looks for DejaVu Sans Mono in three hardcoded locations: a Linux apt
# path, /Library/Fonts, and a Windows path. On a real macOS machine, a
# fresh Pillow install does not place DejaVu Sans Mono in /Library/Fonts
# (that directory holds Apple's bundled fonts, not DejaVu), so font()
# hits none of the three paths and calls sys.exit("font ... not found"),
# and the documented one-command regeneration crashes with no images
# written, despite Pillow being installed exactly as documented.
#
# This test does not depend on whether the machine running it happens to
# have DejaVu installed somewhere incidental (e.g. pulled in by an
# unrelated tool). It imports scripts/screenshots.py in a throwaway venv
# with only Pillow installed, forces each of the three hardcoded
# (directory, filename) lookups that font() currently performs to report
# "does not exist" (faithfully simulating the fresh-macOS-with-only-Pillow
# case from the issue), and asserts that font() still returns a usable
# font for both the regular and bold weights instead of exiting. Any
# other filesystem path is left untouched, so a fix that bundles a .ttf
# under the repo (found via a real, untouched path) or that falls back to
# ImageFont.load_default() both satisfy this test, while a fix that only
# adds more hardcoded OS directories without a guaranteed fallback does
# not, matching the issue's acceptance criterion that the script must work
# wherever Pillow alone is installed.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

fail() { echo "FAIL: $1" >&2; exit 1; }

python3="$(command -v python3 || true)"
[ -n "$python3" ] || fail "python3 is not available; cannot exercise scripts/screenshots.py."

venv_dir="$(mktemp -d)"
cleanup() { rm -rf "$venv_dir"; }
trap cleanup EXIT

if ! "$python3" -m venv "$venv_dir/venv" >/tmp/screenshots-font-venv.log 2>&1; then
  echo "SKIP: could not create a virtualenv to install Pillow into." >&2
  cat /tmp/screenshots-font-venv.log >&2 || true
  exit 0
fi

venv_python="$venv_dir/venv/bin/python3"

if ! "$venv_python" -m pip install --quiet --disable-pip-version-check Pillow >/tmp/screenshots-font-pip.log 2>&1; then
  echo "SKIP: could not install Pillow (requires network access)." >&2
  cat /tmp/screenshots-font-pip.log >&2 || true
  exit 0
fi

checker="$venv_dir/check_font.py"
cat > "$checker" << 'PYEOF'
import importlib.util
import os
import sys

repo_root = sys.argv[1]
script_path = os.path.join(repo_root, "scripts", "screenshots.py")

spec = importlib.util.spec_from_file_location("screenshots_under_test", script_path)
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

# The three OS-specific locations the unfixed font() helper hardcodes.
# None of these is where a fresh macOS Pillow install puts DejaVu.
broken_dirs = (
    "/usr/share/fonts/truetype/dejavu",
    "/Library/Fonts",
    "C:/Windows/Fonts",
)
broken_names = ("DejaVuSansMono.ttf", "DejaVuSansMono-Bold.ttf")
broken_paths = {os.path.join(d, n) for d in broken_dirs for n in broken_names}

real_exists = os.path.exists

def fake_exists(path):
    if path in broken_paths:
        return False
    return real_exists(path)

os.path.exists = fake_exists

try:
    regular = mod.font()
    bold = mod.font(bold=True)
    # Confirm both are actually usable Pillow fonts, not just truthy objects.
    regular.getlength("M")
    bold.getlength("M")
except SystemExit as e:
    print(f"font() raised SystemExit: {e}", file=sys.stderr)
    sys.exit(1)
finally:
    os.path.exists = real_exists

print("font() succeeded without any of the three hardcoded OS font locations")
PYEOF

output="$("$venv_python" -I "$checker" "$repo_root" 2>&1)" && exit_code=0 || exit_code=$?

if [ "$exit_code" -ne 0 ]; then
  fail "scripts/screenshots.py's font() still exits instead of finding DejaVu Sans Mono (or falling back) when none of its three hardcoded OS paths have the font, reproducing the macOS crash from issue #10. Output:
$output"
fi

echo "PASS: $output"
