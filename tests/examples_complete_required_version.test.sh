#!/usr/bin/env bash
# Regression test for issue #20.
#
# examples/complete/main.tf declares `required_version = ">= 1.6.0"`,
# advertising that Terraform 1.6.x is sufficient to use the example. But the
# example's module "vpc" block sources the root module (`../..`), and
# versions.tf there requires `>= 1.7.0` (raised in a prior fix for issue #9,
# because tests/vpc.tftest.hcl uses mock_provider, a 1.7+ feature). The
# example's own constraint was never updated to match, so it falsely
# advertises a Terraform version that the module it calls actually rejects.
#
# Reproduced directly against a real Terraform 1.6.6 binary (via Docker):
#   $ docker run --rm -v "$PWD:/workspace" -w /workspace/examples/complete \
#       --entrypoint terraform hashicorp/terraform:1.6.6 init -backend=false
#   Error: Unsupported Terraform Core version
#     on ../../versions.tf line 2, in terraform:
#      2:   required_version = ">= 1.7.0"
#   Module module.vpc (from ../..) does not support Terraform version 1.6.6.
#
# This test encodes the underlying invariant statically: the minimum
# Terraform version examples/complete/main.tf advertises must be at least as
# high as the minimum versions.tf (the module it calls) actually requires.
# A dynamic re-run of the exact reproduction above can't serve as the
# regression check here: once main.tf's floor is correctly raised to match
# versions.tf (>= 1.7.0), Terraform 1.6.6 is *correctly* rejected too (it's
# below the new, consistent floor), so "does 1.6.6 succeed" can't
# distinguish the fixed state from the broken one. What must hold instead,
# both now and after the fix, is that the example's own floor is never
# lower than the floor of the module it sources -- which is exactly what
# this test checks.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

fail() { echo "FAIL: $1" >&2; exit 1; }

extract_floor() {
  # Pulls the X.Y.Z out of a line like: required_version = ">= 1.7.0"
  # Fails loudly if the file's constraint isn't a simple ">=" floor, since
  # this test can't meaningfully compare anything else.
  local file="$1"
  local line
  line="$(grep -m1 'required_version' "$file")" \
    || fail "$file has no required_version line to check."
  [[ "$line" =~ \>=\ *([0-9]+\.[0-9]+\.[0-9]+) ]] \
    || fail "$file's required_version ('$line') is not a simple '>= X.Y.Z' constraint that this test knows how to compare."
  echo "${BASH_REMATCH[1]}"
}

example_file="$repo_root/examples/complete/main.tf"
module_file="$repo_root/versions.tf"

example_floor="$(extract_floor "$example_file")"
module_floor="$(extract_floor "$module_file")"

# Lowest-version-first sort: if the example's floor sorts first (and isn't
# equal), it is strictly lower than the module's floor, i.e. inconsistent.
lowest="$(printf '%s\n%s\n' "$example_floor" "$module_floor" | sort -V | head -n1)"

if [ "$lowest" = "$example_floor" ] && [ "$example_floor" != "$module_floor" ]; then
  fail "examples/complete/main.tf advertises required_version >= $example_floor, but it calls the root module (../..) whose versions.tf requires >= $module_floor. A user on the oldest Terraform version the example claims to support ($example_floor) will have 'terraform init' fail deep inside module.vpc with an Unsupported Terraform Core version error, instead of the example's own constraint ever warning them up front."
fi

echo "PASS: examples/complete/main.tf's required_version floor ($example_floor) is consistent with (>=) versions.tf's floor ($module_floor)."
