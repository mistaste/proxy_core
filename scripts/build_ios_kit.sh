#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_DIR="$ROOT_DIR/src"
BUILD_DIR="$ROOT_DIR/build"
XCFRAMEWORK="$BUILD_DIR/ProxyCoreKit.xcframework"
ZIP_PATH="$BUILD_DIR/ProxyCoreKit.xcframework.zip"
TOOLS_DIR="${PROXY_CORE_TOOLS_DIR:-$ROOT_DIR/.dart_tool/gomobile-tools}"
MOBILE_VERSION="v0.0.0-20250911085028-6912353760cf"
MINIMUM_IOS_VERSION="${IPHONEOS_DEPLOYMENT_TARGET:-15.6}"

export IPHONEOS_DEPLOYMENT_TARGET="$MINIMUM_IOS_VERSION"
export PATH="$TOOLS_DIR:$PATH"

for tool in go xcodebuild ditto swift plutil lipo otool; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "Required build tool is missing: $tool" >&2
    exit 1
  }
done

mkdir -p "$TOOLS_DIR" "$BUILD_DIR"

echo "Installing pinned gomobile tools ($MOBILE_VERSION)..."
GOBIN="$TOOLS_DIR" go install "golang.org/x/mobile/cmd/gomobile@$MOBILE_VERSION"
GOBIN="$TOOLS_DIR" go install "golang.org/x/mobile/cmd/gobind@$MOBILE_VERSION"
gomobile init

rm -rf "$XCFRAMEWORK" "$ZIP_PATH"

echo "Building ProxyCoreKit for iOS device and simulator..."
(
  cd "$SOURCE_DIR"
  gomobile bind \
    -trimpath \
    -ldflags="-s -w" \
    -target=ios \
    -o "$XCFRAMEWORK" \
    ./ios
)

test -d "$XCFRAMEWORK" || {
  echo "gomobile did not produce the expected XCFramework" >&2
  exit 1
}

# Xcode 26 currently makes gomobile write MinimumOSVersion=100.0 even though
# the Mach-O load commands target supported iOS versions. Repair both the
# device and simulator framework plists before packaging the binary target.
while IFS= read -r info_plist; do
  plutil -replace MinimumOSVersion -string "$MINIMUM_IOS_VERSION" "$info_plist"
  actual_minimum="$(plutil -extract MinimumOSVersion raw "$info_plist")"
  if [[ "$actual_minimum" != "$MINIMUM_IOS_VERSION" ]]; then
    echo "Unexpected MinimumOSVersion in $info_plist: $actual_minimum" >&2
    exit 1
  fi
done < <(find "$XCFRAMEWORK" -path '*/ProxyCoreKit.framework/Info.plist' -type f -print)

DEVICE_BINARY="$XCFRAMEWORK/ios-arm64/ProxyCoreKit.framework/ProxyCoreKit"
SIMULATOR_BINARY="$XCFRAMEWORK/ios-arm64_x86_64-simulator/ProxyCoreKit.framework/ProxyCoreKit"
test -f "$DEVICE_BINARY" && test -f "$SIMULATOR_BINARY" || {
  echo "gomobile produced an unexpected iOS XCFramework layout" >&2
  exit 1
}
lipo "$DEVICE_BINARY" -verify_arch arm64
lipo "$SIMULATOR_BINARY" -verify_arch arm64 x86_64

ditto -c -k --sequesterRsrc --keepParent "$XCFRAMEWORK" "$ZIP_PATH"
CHECKSUM="$(swift package compute-checksum "$ZIP_PATH")"

echo "Built: $XCFRAMEWORK"
echo "Minimum iOS: $MINIMUM_IOS_VERSION"
echo "SwiftPM checksum: $CHECKSUM"
