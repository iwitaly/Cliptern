#!/bin/bash
# By default publishable packages use ad hoc signing. For notarized releases,
# supply a Developer ID Application fingerprint and a notarytool profile.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/identity.sh
source scripts/sparkle-signing.sh
tmp_root="${TMPDIR:-/tmp}"
work=$(mktemp -d "${tmp_root%/}/cliptern-dmg.XXXXXXXX")
mount="$work/volume"
cleanup() {
  if [[ -d "$mount/Cliptern.app" ]]; then
    hdiutil detach "$mount" -quiet || return
  fi
  rm -rf -- "$work"
}
trap cleanup EXIT
derived="${CLIPTERN_DERIVED_DATA:-$work/DerivedData}"
identity="${CLIPTERN_DEVELOPER_IDENTITY:-}"
profile="${CLIPTERN_NOTARY_PROFILE:-}"
if [[ -z "$identity" && -z "$profile" ]]; then
  signing=adhoc
  identity=-
  adhoc_entitlements "$work/adhoc.entitlements"
  entitlements="$work/adhoc.entitlements"
else
  signing=developer-id
  entitlements="$PWD/Cliptern/Cliptern.entitlements"
  identity="$(printf '%s' "$identity" | tr '[:lower:]' '[:upper:]')"
  if [[ ! "$identity" =~ ^[0-9A-F]{40}$ || -z "$profile" ]]; then
    echo "Supply both CLIPTERN_DEVELOPER_IDENTITY and CLIPTERN_NOTARY_PROFILE." >&2
    exit 1
  fi
  if ! security find-identity -v -p codesigning | awk '/"Developer ID Application: / {print toupper($2)}' | grep -Fx "$identity" >/dev/null; then
    echo "No matching Developer ID Application certificate. Refusing to distribute a development build." >&2
    exit 1
  fi
fi
cat > "$work/Signing.xcconfig" <<EOF
CODE_SIGN_STYLE = Manual
CODE_SIGN_INJECT_BASE_ENTITLEMENTS = NO
CODE_SIGN_IDENTITY = $identity
CODE_SIGN_IDENTITY[sdk=macosx*] = $identity
EOF
xcodebuild -quiet -project Cliptern.xcodeproj -scheme Cliptern -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$derived" \
  -onlyUsePackageVersionsFromResolvedFile 'ARCHS=arm64 x86_64' ONLY_ACTIVE_ARCH=NO \
  -xcconfig "$work/Signing.xcconfig" CLIPTERN_ENTITLEMENTS="$entitlements" CLIPTERN_UPDATE_CHANNEL=public build

app="$derived/Build/Products/Release/Cliptern.app"
plist="$app/Contents/Info.plist"
version=$(plutil -extract CFBundleShortVersionString raw "$plist")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
[[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == "$bundle_id" ]]
[[ "$(plutil -extract CFBundleExecutable raw "$plist")" == Cliptern ]]
[[ ! -e "$app/Contents/embedded.provisionprofile" ]]
if [[ "$signing" == developer-id ]]; then
  sign_sparkle_app "$app" "$identity" --timestamp
  codesign --verify -R='anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists' "$app"
else
  details="$(codesign -dv --verbose=2 "$app" 2>&1)"
  grep -qx 'Signature=adhoc' <<<"$details"
fi
verify_sparkle_app "$app" public "$signing"

name="Cliptern-$version.dmg"
mkdir "$work/stage" "$mount"
ditto --noextattr --norsrc "$app" "$work/stage/Cliptern.app"
ln -s /Applications "$work/stage/Applications"
hdiutil create -quiet -volname Cliptern -srcfolder "$work/stage" -fs HFS+ -format UDZO "$work/$name"
if [[ "$signing" == developer-id ]]; then
  codesign --sign "$identity" --timestamp "$work/$name"
  xcrun notarytool submit "$work/$name" --keychain-profile "$profile" --wait --output-format plist > "$work/notary.plist"
  if [[ "$(plutil -extract status raw "$work/notary.plist")" != Accepted ]]; then
    echo "Apple did not accept this disk image. Check the notarytool submission log." >&2
    exit 1
  fi
  xcrun stapler staple "$work/$name"
  xcrun stapler validate "$work/$name"
fi
hdiutil verify "$work/$name"
hdiutil attach "$work/$name" -readonly -nobrowse -mountpoint "$mount"
[[ "$(readlink "$mount/Applications")" == /Applications ]]
codesign --verify --deep --strict "$mount/Cliptern.app"
lipo -archs "$mount/Cliptern.app/Contents/MacOS/Cliptern"
cmp "$app/Contents/MacOS/Cliptern" "$mount/Cliptern.app/Contents/MacOS/Cliptern"
hdiutil detach "$mount"
mkdir -p artifacts
mv "$work/$name" artifacts/
(cd artifacts && shasum -a 256 "$name" | tee "$name.sha256")
