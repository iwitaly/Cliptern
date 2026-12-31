# Sourced by the installers and CI from the project root.
# A teamless signature cannot pass library validation when loading Sparkle.
# Keep this exception out of every Apple-signed build and retain the sandbox.
adhoc_entitlements() {
  cp Cliptern/Cliptern.entitlements "$1"
  /usr/libexec/PlistBuddy -c 'Add :com.apple.security.cs.disable-library-validation bool true' "$1"
}

# Xcode's Code Sign on Copy signs the framework, but not its embedded helpers.
# Re-sign from the inside out, keeping the downloader and host entitlements.
sign_sparkle_app() {
  local app="$1" identity="$2" timestamp="$3"
  local framework="$app/Contents/Frameworks/Sparkle.framework"
  local root="$framework/Versions/Current"
  local flags=(--force --sign "$identity" --options runtime "$timestamp")
  codesign "${flags[@]}" "$root/XPCServices/Installer.xpc"
  codesign "${flags[@]}" --preserve-metadata=entitlements "$root/XPCServices/Downloader.xpc"
  codesign "${flags[@]}" "$root/Autoupdate"
  codesign "${flags[@]}" "$root/Updater.app"
  codesign "${flags[@]}" "$framework"
  codesign "${flags[@]}" --preserve-metadata=entitlements "$app"
}

# Xcode 27 and earlier lipo versions differ in how they parse -verify_arch.
verify_universal_binary() {
  local arches
  arches="$(lipo -archs "$1")"
  [[ " $arches " == *" arm64 "* && " $arches " == *" x86_64 "* ]] || {
    echo "Missing architecture in $1 ($arches)" >&2
    return 1
  }
}

verify_sparkle_app() {
  local app="$1" channel="$2" signing="$3"
  local plist="$app/Contents/Info.plist" binary="$app/Contents/MacOS/Cliptern"
  local root="$app/Contents/Frameworks/Sparkle.framework/Versions/Current"
  local key setting helper executable entitlements
  codesign --verify --deep --strict "$app"
  [[ "$(plutil -extract ClipternUpdateChannel raw "$plist")" == "$channel" ]]
  [[ "$(plutil -extract SUFeedURL raw "$plist")" == https://raw.githubusercontent.com/iwitaly/Cliptern/updates/appcast.xml ]]
  key=$(plutil -extract SUPublicEDKey raw "$plist")
  [[ "$key" =~ ^[A-Za-z0-9+/]{43}=$ ]]
  for setting in SURequireSignedFeed SURequireFeedBundleIdentifier SUEnableInstallerLauncherService SUEnableDownloaderService; do
    [[ "$(plutil -extract "$setting" raw "$plist")" == true ]]
  done
  otool -L "$binary" | grep -F 'Sparkle.framework/' >/dev/null
  for helper in "$root"/XPCServices/{Installer,Downloader}.xpc "$root/Updater.app"; do
    executable=$(plutil -extract CFBundleExecutable raw "$helper/Contents/Info.plist")
    [[ -x "$helper/Contents/MacOS/$executable" ]]
    if [[ "$channel" == public ]]; then
      verify_universal_binary "$helper/Contents/MacOS/$executable"
    fi
  done
  [[ -x "$root/Sparkle" && -x "$root/Autoupdate" ]]
  if [[ "$channel" == public ]]; then
    for executable in "$binary" "$root/Sparkle" "$root/Autoupdate"; do
      verify_universal_binary "$executable"
    done
  fi
  entitlements=$(codesign --display --xml --entitlements - "$app" 2>/dev/null | plutil -convert xml1 -o - -)
  grep -F "<string>$bundle_id-spks</string>" <<<"$entitlements" >/dev/null
  grep -F "<string>$bundle_id-spki</string>" <<<"$entitlements" >/dev/null
  grep -F '<key>com.apple.security.app-sandbox</key>' <<<"$entitlements" >/dev/null
  if [[ "$signing" != adhoc && "$entitlements" == *com.apple.security.cs.disable-library-validation* ]]; then
    echo "Refusing an Apple-signed build with library validation disabled." >&2
    return 1
  fi
}
