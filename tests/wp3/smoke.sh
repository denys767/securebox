#!/usr/bin/env bash
# Signs in as each demo user and checks the claims in the ID token.
set -uo pipefail
source identity/env.sh >/dev/null
fail=0

check () {
  local user="$1" want_tenant="$2" want_group="$3"
  local token claims tenant group

  token=$(bash contracts/tools/get-token.sh "$user")
  claims=$(bash identity/decode-jwt.sh "$token")
  tenant=$(echo "$claims" | jq -r '."custom:tenant_id"')
  group=$(echo "$claims" | jq -r '."cognito:groups" | join(",")')

  if [ "$tenant" = "$want_tenant" ] && [[ "$group" == *"$want_group"* ]]; then
    echo "PASS $user tenant=$tenant groups=$group"
  else
    echo "FAIL $user tenant=$tenant groups=$group" >&2
    fail=1
  fi
  sleep 31
}

check alice org-a tenant-admin
check bob   org-a member
check carol org-b tenant-admin
check dave  org-b member

exit $fail
