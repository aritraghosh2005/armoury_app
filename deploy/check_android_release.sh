#!/usr/bin/env bash
# Require verified release identity and a build newer than the largest
# version observed among distributed variants.
set -euo pipefail

fail() { printf '%s\n' "$1" >&2; exit 1; }
valid_code() { [[ $1 =~ ^[1-9][0-9]{0,9}$ ]] && (( $1 <= 2100000000 )); }

mode=${1:-}
expected_package=${ANDROID_EXPECTED_APPLICATION_ID:-}
baseline=${ANDROID_MAX_DISTRIBUTED_VERSION_CODE:-}
requested=${ANDROID_RELEASE_VERSION_CODE:-}

[[ $expected_package =~ ^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+$ ]] ||
  fail 'A verified Android application ID is required.'
valid_code "$baseline" || fail 'A verified maximum distributed Android version code is required.'
valid_code "$requested" || fail 'A valid Android release version code is required.'
(( requested > baseline )) || fail 'The release version must exceed every verified distributed version.'

case "$mode:$#" in
  config:1) ;;
  apk:2)
    # AAPT2 emits the package line once with the package and version code first.
    metadata=$(sed -n "s/^package: name='\([^']*\)' versionCode='\([^']*\)'.*$/\1|\2/p" "$2")
    [[ $metadata == "$expected_package|$requested" ]] ||
      fail 'Built APK application ID or version does not match the release settings.'
    ;;
  *) fail 'Unknown Android release validation step.' ;;
esac
