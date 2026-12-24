#!/usr/bin/env bash
# Validate environment identity before any Supabase action or release signing.
set -euo pipefail

die() { printf '%s\n' "$1" >&2; exit 1; }
is_ref() { [[ $1 =~ ^[a-z0-9]{20}$ ]]; }

mode=${1:-}
target=${2:-}
production=${ARMOURY_PRODUCTION_PROJECT_REF:-}
staging=${ARMOURY_STAGING_PROJECT_REF:-}

is_ref "$production" || die 'A verified production project reference is required.'
is_ref "$staging" || die 'A verified staging project reference is required.'
[[ $production != "$staging" ]] || die 'Staging must not be the production project.'

if [[ $mode == pins && $# == 1 ]]; then
  [[ -n ${GITHUB_OUTPUT:-} ]] || die 'GitHub output file is required.'
  printf 'production=%s\nstaging=%s\n' "$production" "$staging" >> "$GITHUB_OUTPUT"
  exit 0
fi

case "$mode:$target:$#" in
  hosted:staging:2|android:staging:2) expected=$staging ;;
  hosted:production:2|android:production:2) expected=$production ;;
  *) die 'Unknown Armoury deployment mode or target.' ;;
esac

configured=${SUPABASE_PROJECT_REF:-}
is_ref "$configured" || die 'Protected environment project reference is missing or malformed.'
[[ $configured == "$expected" ]] || die 'Protected environment project does not match its verified repository reference.'

if [[ $mode == android ]]; then
  origin=${SUPABASE_URL:-}
  [[ ${origin%/} == "https://$expected.supabase.co" ]] ||
    die 'Android build origin does not match its verified project.'
fi
