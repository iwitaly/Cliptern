#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source scripts/identity.sh
source scripts/sparkle-signing.sh
default_dir="$HOME/Downloads/Cliptern"
previous_dir="$HOME/Downloads/${bundle_id##*.}"
work="$(mktemp -d "${TMPDIR:-/tmp}/cliptern-build.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
fail() { echo "$*" >&2; exit 1; }
identifier() { /usr/bin/plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist"; }
validate_bundle() {
  local name="${1##*/}"
  [[ -d "$1" && ! -L "$1" && "$(identifier "$1")" == "$bundle_id" &&
     "$(/usr/bin/plutil -extract CFBundleExecutable raw "$1/Contents/Info.plist")" == "${name%.app}" ]] ||
    fail "Unexpected application at $1. Leaving it untouched."
}
installed_path() {
  local folder candidate found=""
  for folder in "$default_dir" "$previous_dir"; do
    for candidate in "$folder/Cliptern.app" "$folder/$previous_name.app"; do
      [[ -e "$candidate" || -L "$candidate" ]] || continue
      validate_bundle "$candidate"
      [[ -z "$found" || "$found" == "$candidate" ]] ||
        fail "Found two installations at $found and $candidate. Leaving both untouched."
      found="$candidate"
    done
  done
  echo "$found"
}
check_instance() {
  "$work/instance" "$1" "$2" "$bundle_id" "$previous_name"
}
signer() {
  /usr/bin/codesign --display --extract-certificates="$work/$2" "$1" 2>/dev/null || return 1
  /usr/bin/shasum -a 1 "$work/${2}0" | awk '{print toupper($1)}'
}

[[ $# == 0 || ( $# == 1 && $1 == --check-signing ) ]] || fail "Usage: $0 [--check-signing]"
installed="$(installed_path)"
destination="$default_dir"
if [[ -n "$installed" ]]; then
  destination="${installed%/*}"
elif [[ -f "$previous_dir/Signing.local" && ! -f "$default_dir/Signing.local" ]]; then
  destination="$previous_dir"
fi
app="$destination/Cliptern.app"

# The installed signature pins the identity after the first signed update.
previous_requirement=""
installed_identity=""
launch_checks=50
if [[ -n "$installed" ]]; then
  /usr/bin/codesign --verify --deep "$installed"
  details="$(/usr/bin/codesign --display --verbose=2 "$installed" 2>&1)"
  if grep -qx 'Signature=adhoc' <<< "$details"; then
    echo "Migrating from ad hoc signing may require one more macOS permission prompt."
    # Allow time for a first-launch sandbox container access prompt.
    launch_checks=400
  else
    installed_identity="$(signer "$installed" installed)" || fail "Cannot read the installed signing certificate."
    previous_requirement="$(/usr/bin/codesign -d -r- "$installed" 2>&1 | sed -n 's/^designated => //p')"
    [[ -n "$previous_requirement" ]] || fail "Cannot read the installed code requirement."
  fi
fi

identity="${CLIPTERN_SIGNING_IDENTITY:-$installed_identity}"
if [[ -z "$identity" && -f "$destination/Signing.local" ]]; then
  identity="$(cat "$destination/Signing.local")"
fi
identities="$(/usr/bin/security find-identity -v -p codesigning | awk '/"Apple Development: / { print toupper($2) }')"
if [[ -z "$identity" ]]; then
  [[ -n "$identities" ]] || fail "No valid Apple Development identity. Create one in Xcode first."
  [[ "$identities" != *$'\n'* ]] || fail "Multiple certificates. Choose an Apple Development fingerprint as described in docs/BUILDING.md."
  identity="$identities"
fi
identity="$(printf '%s' "$identity" | tr '[:lower:]' '[:upper:]')"
[[ "$identity" =~ ^[0-9A-F]{40}$ ]] || fail "Expected a 40-character signing certificate fingerprint."
grep -Fxq "$identity" <<< "$identities" || fail "Selected Apple Development identity unavailable. Keeping the installed app."
echo "Using Apple Development certificate ending in ${identity: -6}."
if [[ "${1:-}" == --check-signing ]]; then exit 0; fi

xcrun swiftc scripts/CheckInstance.swift -o "$work/instance"
check_instance "${installed:-$app}" before
cat > "$work/Signing.xcconfig" <<EOF
CLIPTERN_UPDATE_CHANNEL = local
CODE_SIGN_STYLE = Manual
CODE_SIGN_INJECT_BASE_ENTITLEMENTS = NO
CODE_SIGN_IDENTITY = $identity
CODE_SIGN_IDENTITY[sdk=macosx*] = $identity
EOF
xcodebuild -project Cliptern.xcodeproj -scheme Cliptern -configuration Release \
  -destination 'platform=macOS' -derivedDataPath "$work/DerivedData" \
  -onlyUsePackageVersionsFromResolvedFile -xcconfig "$work/Signing.xcconfig" build
product="$work/DerivedData/Build/Products/Release/Cliptern.app"
validate_bundle "$product"
sign_sparkle_app "$product" "$identity" --timestamp=none
verify_sparkle_app "$product" local development
/usr/bin/codesign --verify --deep --strict -R="anchor apple generic and identifier \"$bundle_id\"" "$product"
[[ "$(signer "$product" candidate)" == "$identity" ]] || fail "Xcode used a different signing certificate."
if [[ -n "$previous_requirement" ]]; then
  /usr/bin/codesign --verify -R="$previous_requirement" "$product" ||
    fail "The update does not satisfy the installed app's signing requirement. Keeping the installed app."
fi
mkdir -p "$destination"
# Stage on the same volume without a second launchable .app in Downloads.
stage="$destination/.cliptern-install"
mkdir -m 700 "$stage" || fail "Another install is in progress or an earlier install needs recovery at $stage."
cleanup() {
  rm -rf -- "$work"
  if [[ -e "$stage/previous" ]]; then
    echo "Previous build retained at $stage/previous." >&2
  else
    rm -rf -- "$stage"
  fi
}
trap cleanup EXIT
ditto --noextattr --norsrc "$product" "$stage/next"
current="$(installed_path)"
[[ "$current" == "$installed" ]] || fail "Installation changed during build. Please retry."
check_instance "${installed:-$app}" stop
current="$(installed_path)"
[[ "$current" == "$installed" ]] || fail "Installation changed while waiting for the app to quit."
if [[ -n "$installed" ]]; then mv "$installed" "$stage/previous"; fi
if mv "$stage/next" "$app" && /usr/bin/codesign --verify --deep "$app" && /usr/bin/open "$app"; then
  for ((attempt=0; attempt<launch_checks; attempt++)); do
    if check_instance "$app" check >/dev/null; then
      sleep 0.4
      if check_instance "$app" check; then
        rm -rf -- "$stage/previous"
        exit 0
      fi
    fi
    sleep 0.15
  done
fi
echo "Could not verify the new build. Checking whether rollback is safe." >&2
check_instance "$app" stop
if [[ -d "$app" && ! -e "$stage/next" ]]; then mv "$app" "$stage/failed"; fi
if [[ -d "$stage/previous" ]]; then
  [[ ! -e "$installed" && ! -L "$installed" ]] || fail "Cannot safely restore $installed."
  mv "$stage/previous" "$installed"
  /usr/bin/open "$installed"
fi
exit 1
