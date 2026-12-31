# Source from the repository root. Read literal settings shared with Xcode.
identity_setting() {
  awk -F '[[:space:]]*=[[:space:]]*' -v key="$1" '$1 == key { print $2 }' Credits.xcconfig
}

bundle_id="$(identity_setting PRODUCT_BUNDLE_IDENTIFIER)"
previous_name="$(identity_setting CLIPTERN_PREVIOUS_NAME)"
if [[ ! "$bundle_id" =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$ ||
      ! "$previous_name" =~ ^[A-Za-z0-9][A-Za-z0-9[:space:]-]*$ ||
      "$previous_name" == *$'\n'* ]]; then
  echo "Missing or invalid application identity in Credits.xcconfig." >&2
  exit 1
fi
