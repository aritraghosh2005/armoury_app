#!/usr/bin/env bash
set -euo pipefail

gate="$(dirname "$0")/check_android_release.sh"
tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
export ANDROID_EXPECTED_APPLICATION_ID=com.armoury
export ANDROID_MAX_DISTRIBUTED_VERSION_CODE=2001
export ANDROID_RELEASE_VERSION_CODE=2002

bad() {
  if "$@" >/dev/null 2>&1; then
    printf 'Expected Android identity preflight to fail: %s\n' "$*" >&2
    exit 1
  fi
}

bash "$gate" config
printf '%s\n' "package: name='com.armoury' versionCode='2002' versionName='1.1.0'" > "$tmp"
bash "$gate" apk "$tmp"

ANDROID_EXPECTED_APPLICATION_ID='' bad bash "$gate" config
ANDROID_EXPECTED_APPLICATION_ID='com..armoury' bad bash "$gate" config
ANDROID_MAX_DISTRIBUTED_VERSION_CODE='' bad bash "$gate" config
ANDROID_RELEASE_VERSION_CODE='' bad bash "$gate" config
ANDROID_RELEASE_VERSION_CODE=2 bad bash "$gate" config
ANDROID_RELEASE_VERSION_CODE=2001 bad bash "$gate" config
ANDROID_RELEASE_VERSION_CODE=02002 bad bash "$gate" config
ANDROID_RELEASE_VERSION_CODE=2100000001 bad bash "$gate" config
ANDROID_RELEASE_VERSION_CODE='2002+1' bad bash "$gate" config
ANDROID_EXPECTED_APPLICATION_ID=com.orcus.armoury_flutter bad bash "$gate" apk "$tmp"
ANDROID_RELEASE_VERSION_CODE=2003 bad bash "$gate" apk "$tmp"
printf '%s\n' "package: name='com.armoury' versionCode='2002'" >> "$tmp"
bad bash "$gate" apk "$tmp"
printf '%s\n' 'All Android release identity preflight cases passed.'
