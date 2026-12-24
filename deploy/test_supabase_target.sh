#!/usr/bin/env bash
set -euo pipefail

gate="$(dirname "$0")/check_supabase_target.sh"
tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT

prod=aaaaaaaaaaaaaaaaaaaa
stage=bbbbbbbbbbbbbbbbbbbb
other=cccccccccccccccccccc
export ARMOURY_PRODUCTION_PROJECT_REF=$prod ARMOURY_STAGING_PROJECT_REF=$stage
export GITHUB_OUTPUT=$tmp

bad() {
  if "$@" >/dev/null 2>&1; then
    printf 'Expected target preflight to fail: %s\n' "$*" >&2
    exit 1
  fi
}

bash "$gate" pins
grep -Fx "production=$prod" "$tmp" >/dev/null
grep -Fx "staging=$stage" "$tmp" >/dev/null
SUPABASE_PROJECT_REF=$stage bash "$gate" hosted staging
SUPABASE_PROJECT_REF=$prod bash "$gate" hosted production
SUPABASE_PROJECT_REF=$prod SUPABASE_URL="https://$prod.supabase.co/" bash "$gate" android production
ARMOURY_STAGING_PROJECT_REF=$prod bad bash "$gate" pins
ARMOURY_STAGING_PROJECT_REF='' bad bash "$gate" pins
ARMOURY_PRODUCTION_PROJECT_REF=bad bad bash "$gate" pins
SUPABASE_PROJECT_REF=$prod bad bash "$gate" hosted staging
SUPABASE_PROJECT_REF=$stage bad bash "$gate" hosted production
SUPABASE_PROJECT_REF=$other bad bash "$gate" hosted staging
SUPABASE_PROJECT_REF='' bad bash "$gate" hosted staging
SUPABASE_PROJECT_REF=$stage SUPABASE_URL="https://$stage.supabase.co" bad bash "$gate" android production
SUPABASE_PROJECT_REF=$prod SUPABASE_URL="https://$stage.supabase.co" bad bash "$gate" android production
SUPABASE_PROJECT_REF=$prod SUPABASE_URL="http://$prod.supabase.co" bad bash "$gate" android production
SUPABASE_PROJECT_REF=$prod SUPABASE_URL="https://$prod.supabase.co/rewrite" bad bash "$gate" android production
SUPABASE_PROJECT_REF=$prod bad bash "$gate" hosted unexpected
SUPABASE_PROJECT_REF=$stage SUPABASE_URL="https://$stage.supabase.co" bash "$gate" android staging
SUPABASE_PROJECT_REF=$prod SUPABASE_URL="https://$prod.supabase.co" bad bash "$gate" android staging
SUPABASE_PROJECT_REF=$stage SUPABASE_URL="https://$prod.supabase.co" bad bash "$gate" android staging
SUPABASE_PROJECT_REF=$stage SUPABASE_URL="https://$stage.supabase.co.invalid" bad bash "$gate" android staging
SUPABASE_PROJECT_REF=$stage SUPABASE_URL="https://$stage.supabase.co?x=1" bad bash "$gate" android staging
SUPABASE_PROJECT_REF=$stage SUPABASE_URL='' bad bash "$gate" android staging
printf '%s\n' 'All project identity preflight cases passed.'
