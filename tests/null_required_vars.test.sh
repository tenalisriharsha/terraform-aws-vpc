#!/usr/bin/env bash
# Regression test for issue #8.
#
# public_subnets, private_subnets and azs have no default and are not
# declared `nullable = false`, so Terraform treats null as a legal value for
# them (e.g. from a wrapper module doing
# `public_subnets = var.use_default ? null : [...]`). Instead of Terraform's
# normal, caller-friendly "Required variable not set" error, a null value
# currently crashes deep inside the unrelated AZ-length precondition (or the
# subnet-mapping locals) in this module with a confusing
# "Invalid function argument"/"Iteration over null value" error that points
# at main.tf/locals.tf instead of at the offending variable.
#
# tests/vpc.tftest.hcl uses mock_provider and cannot distinguish Terraform's
# own "required variable" error from the module's internal crash, because
# expect_failures only tracks validation-block/precondition conditions, not
# this kind of fundamental error. This test instead consumes the module the
# way a real caller does (source = <repo>, real aws provider, dummy
# credentials so no AWS account or network calls are involved) and inspects
# the raw plan output.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

fail() { echo "FAIL: $1" >&2; exit 1; }

if ! command -v terraform >/dev/null 2>&1; then
  echo "SKIP: terraform is not available." >&2
  exit 0
fi

workdir="$(mktemp -d)"
cleanup() { rm -rf "$workdir"; }
trap cleanup EXIT

write_main_tf() {
  local null_var="$1"
  local azs_value='["us-east-1a"]'
  local public_value='["10.0.1.0/24"]'
  local private_value='["10.0.101.0/24"]'

  case "$null_var" in
    azs) azs_value="null" ;;
    public_subnets) public_value="null" ;;
    private_subnets) private_value="null" ;;
    *) fail "unknown null_var: $null_var" ;;
  esac

  cat > "$workdir/main.tf" <<EOF
terraform {
  required_version = ">= 1.6.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0, < 6.0"
    }
  }
}

provider "aws" {
  region                      = "us-east-1"
  access_key                  = "test"
  secret_key                  = "test"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
}

module "vpc" {
  source = "$repo_root"

  name       = "repro"
  cidr_block = "10.0.0.0/16"

  azs             = $azs_value
  public_subnets  = $public_value
  private_subnets = $private_value
}
EOF
}

# Reuse this checkout's already-downloaded aws provider when present
# (.terraform/ is gitignored, so this is only a local/offline convenience;
# a fresh CI checkout falls through to a normal network init).
init_env=()
if [ -d "$repo_root/.terraform/providers" ]; then
  init_env=(env "TF_PLUGIN_CACHE_DIR=$repo_root/.terraform/providers")
fi

write_main_tf "public_subnets"

if ! "${init_env[@]}" terraform -chdir="$workdir" init -input=false -backend=false >"$workdir/init.log" 2>&1; then
  echo "SKIP: terraform init failed (likely no network access to the provider registry)." >&2
  cat "$workdir/init.log" >&2
  exit 0
fi

check_null_var_rejected() {
  local null_var="$1"
  write_main_tf "$null_var"

  local output exit_code
  output="$(terraform -chdir="$workdir" plan -input=false 2>&1)" && exit_code=0 || exit_code=$?

  [ "$exit_code" -ne 0 ] \
    || fail "terraform plan unexpectedly succeeded with $null_var = null; expected it to be rejected."

  if grep -q 'Plan:.*to add' <<<"$output"; then
    fail "terraform plan got as far as planning resources before failing on $null_var = null; expected a fail-fast error. Output:
$output"
  fi

  if grep -qE 'Invalid function argument|Iteration over null value' <<<"$output"; then
    fail "terraform plan failed with an internal crash (length()/for-expression on a null value) instead of Terraform's standard required-variable error for $null_var. Output:
$output"
  fi

  grep -qi "required variable" <<<"$output" \
    || fail "terraform plan failed on $null_var = null, but not with Terraform's standard \"required variable\" error. Output:
$output"

  grep -q "var.$null_var" <<<"$output" \
    || fail "terraform plan failed on $null_var = null, but the error does not name var.$null_var. Output:
$output"

  echo "PASS: $null_var = null is rejected by Terraform's standard required-variable error."
}

check_null_var_rejected "public_subnets"
check_null_var_rejected "private_subnets"
check_null_var_rejected "azs"
