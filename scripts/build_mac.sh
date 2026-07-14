#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_DIR="$ROOT_DIR/src"
FRAMEWORKS_DIR="$ROOT_DIR/macos/Frameworks"
XCFRAMEWORK="$FRAMEWORKS_DIR/ProxyCoreKit.xcframework"
ZIP_PATH="$FRAMEWORKS_DIR/ProxyCoreKit.xcframework.zip"
TOOLS_DIR="${PROXY_CORE_TOOLS_DIR:-$ROOT_DIR/.dart_tool/gomobile-tools}"
MOBILE_VERSION="v0.0.0-20250911085028-6912353760cf"
MINIMUM_MACOS_VERSION="${MACOSX_DEPLOYMENT_TARGET:-12.0}"
BUILD_CACHE_DIR="$ROOT_DIR/.dart_tool/go-build-macos-$MINIMUM_MACOS_VERSION"

export MACOSX_DEPLOYMENT_TARGET="$MINIMUM_MACOS_VERSION"
export PATH="$TOOLS_DIR:$PATH"

for tool in go xcodebuild lipo otool plutil ditto; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "Required build tool is missing: $tool" >&2
    exit 1
  }
done

mkdir -p "$TOOLS_DIR" "$FRAMEWORKS_DIR"

echo "Installing pinned gomobile tools ($MOBILE_VERSION)..."
GOBIN="$TOOLS_DIR" go install "golang.org/x/mobile/cmd/gomobile@$MOBILE_VERSION"
GOBIN="$TOOLS_DIR" go install "golang.org/x/mobile/cmd/gobind@$MOBILE_VERSION"
gomobile init

rm -rf "$XCFRAMEWORK" "$ZIP_PATH"
rm -rf "$BUILD_CACHE_DIR"
mkdir -p "$BUILD_CACHE_DIR"
export GOCACHE="$BUILD_CACHE_DIR"

echo "Building ProxyCoreKit for macOS arm64 and x86_64..."
(
  cd "$SOURCE_DIR"
  gomobile bind \
    -trimpath \
    -ldflags="-s -w" \
    -target=macos \
    -o "$XCFRAMEWORK" \
    ./ios
)

BINARY="$(find "$XCFRAMEWORK" -type f \
  -path '*/ProxyCoreKit.framework/Versions/A/ProxyCoreKit' \
  -print -quit)"
INFO_PLIST="$(find "$XCFRAMEWORK" -type f \
  -path '*/ProxyCoreKit.framework/Versions/A/Resources/Info.plist' \
  -print -quit)"

if [[ -z "$BINARY" || -z "$INFO_PLIST" ]]; then
  echo "gomobile produced an unexpected XCFramework layout" >&2
  exit 1
fi

# Xcode 26 currently makes gomobile write MinimumOSVersion=100.0 even when the
# Mach-O load commands use the requested target. Repair the generated plist and
# validate both sources of deployment metadata before publishing the artifact.
plutil -replace MinimumOSVersion -string "$MINIMUM_MACOS_VERSION" "$INFO_PLIST"

lipo "$BINARY" -verify_arch arm64 x86_64

for architecture in arm64 x86_64; do
  versions="$(
    otool -arch "$architecture" -l "$BINARY" \
      | awk '$1 == "minos" { print $2 }' \
      | sort -u \
      | tr '\n' ' ' \
      | xargs
  )"
  if [[ "$versions" != "$MINIMUM_MACOS_VERSION" ]]; then
    echo "Unexpected $architecture deployment targets: ${versions:-none}" >&2
    exit 1
  fi
done

PLIST_MINIMUM="$(plutil -extract MinimumOSVersion raw "$INFO_PLIST")"
if [[ "$PLIST_MINIMUM" != "$MINIMUM_MACOS_VERSION" ]]; then
  echo "Unexpected framework MinimumOSVersion: $PLIST_MINIMUM" >&2
  exit 1
fi

ditto -c -k --sequesterRsrc --keepParent "$XCFRAMEWORK" "$ZIP_PATH"
CHECKSUM="$(swift package compute-checksum "$ZIP_PATH")"

echo "Built: $XCFRAMEWORK"
echo "Architectures: $(lipo -archs "$BINARY")"
echo "Minimum macOS: $PLIST_MINIMUM"
echo "SwiftPM checksum: $CHECKSUM"
