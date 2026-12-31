#!/bin/bash
# Run on the signing Mac after verifying the final (optionally stapled) image.
# Usage: scripts/sign-update.sh path/to/Cliptern.app path/to/Cliptern-X.Y.Z.dmg
set -euo pipefail
[[ $# -eq 2 ]] || { echo "Usage: $0 Cliptern.app Cliptern-X.Y.Z.dmg" >&2; exit 2; }
app="$1"
image="$2"
root="$(cd "$(dirname "$0")/.." && pwd)"
plist="$app/Contents/Info.plist"
read_setting() { plutil -extract "$1" raw "$plist"; }
version=$(read_setting CFBundleShortVersionString)
build=$(read_setting CFBundleVersion)
minimum=$(read_setting LSMinimumSystemVersion)
identity=$(read_setting CFBundleIdentifier)
base="https://github.com/iwitaly/Cliptern"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[1-9][0-9]*$ ]]
[[ "$identity" =~ ^[a-zA-Z0-9.-]+$ && "$minimum" =~ ^[0-9.]+$ ]]
[[ "$(read_setting ClipternUpdateChannel)" == public && "$(read_setting SURequireSignedFeed)" == true ]]
[[ "$(read_setting SUFeedURL)" == https://raw.githubusercontent.com/iwitaly/Cliptern/updates/appcast.xml ]]
[[ -s "$image" && "$(basename "$image")" == "Cliptern-$version.dmg" ]]
codesign --verify --deep --strict "$app"
signer="${SPARKLE_BIN:?Set SPARKLE_BIN to the Sparkle bin directory}/sign_update"
if [[ -n "${CLIPTERN_SPARKLE_KEY_FILE:-}" ]]; then
  key=(--ed-key-file "$CLIPTERN_SPARKLE_KEY_FILE")
else
  key=(--account io.iwitaly.Cliptern)
fi
directory="$(dirname "$image")"
work="$(mktemp -d "$directory/.feed.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
signature=$("$signer" "${key[@]}" -p "$image")
"$signer" "${key[@]}" --verify "$image" "$signature"
# Check the signature against the actual client key, even if sign_update
# was accidentally run with a different Keychain account.
swift "$root/scripts/VerifyArchive.swift" "$app" "$image" "$signature"
url="$base/releases/download/v$version/Cliptern-$version.dmg"
cat >"$work/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Cliptern</title>
    <link>$base/releases</link>
    <sparkle:bundleIdentifier>$identity</sparkle:bundleIdentifier>
    <item>
      <title>Cliptern $version</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$minimum</sparkle:minimumSystemVersion>
      <description><![CDATA[<p><a href="$base/releases/tag/v$version">What's new in Cliptern $version</a></p>]]></description>
      <enclosure url="$url" length="$(stat -f %z "$image")" type="application/octet-stream" sparkle:edSignature="$signature"/>
    </item>
  </channel>
</rss>
XML
"$signer" "${key[@]}" -p "$work/appcast.xml"
"$signer" "${key[@]}" --verify "$work/appcast.xml"
mv "$work/appcast.xml" "$directory/appcast.xml"
echo "Verified the archive and signed feed for Cliptern $version ($build)."
