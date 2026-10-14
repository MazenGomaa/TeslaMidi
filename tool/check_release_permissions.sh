#!/usr/bin/env bash
# CLAUDE.md rule 8: the release build must not contain android.permission.INTERNET,
# including permissions merged in from plugins.
#
# Usage: tool/check_release_permissions.sh            # builds the release APK, then checks
#        tool/check_release_permissions.sh --no-build # checks an existing build
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "${1:-}" != "--no-build" ]]; then
  flutter build apk --release
fi

manifests=$(find build/app/intermediates -path '*release*' -name AndroidManifest.xml \
  \( -path '*merged_manifest*' -o -path '*packaged_manifests*' \) 2>/dev/null || true)
if [[ -z "$manifests" ]]; then
  echo "FAIL: no merged release manifest found under build/app/intermediates" >&2
  exit 2
fi

status=0
for m in $manifests; do
  echo "Checking $m"
  grep -o 'uses-permission[^>]*android:name="[^"]*"' "$m" | sed 's/.*name=/  permission: /' || true
  if grep -q 'android.permission.INTERNET' "$m"; then
    echo "FAIL: INTERNET permission in $m" >&2
    status=1
  fi
done

apk=build/app/outputs/flutter-apk/app-release.apk
if [[ -f "$apk" ]] && command -v aapt >/dev/null; then
  echo "aapt dump permissions $apk"
  aapt dump permissions "$apk"
  if aapt dump permissions "$apk" | grep -q 'android.permission.INTERNET'; then
    echo "FAIL: INTERNET permission in $apk" >&2
    status=1
  fi
fi

[[ $status -eq 0 ]] && echo "OK: no INTERNET permission in the release build."
exit $status
