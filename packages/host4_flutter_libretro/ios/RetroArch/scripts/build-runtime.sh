#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../../../../.." && pwd)"
RA_DIR="$ROOT_DIR/third_party/retroarch"
PATCH_FILE="$(cd "$(dirname "$0")/.." && pwd)/retroarch-92514-embed.patch"
EXPECTED_COMMIT="92514b458027008fe7cca3680bc5f3c7e125725c"
BUILD_ROOT="${TMPDIR:-/tmp}/host4-retroarch-runtime"
WORKTREE="$BUILD_ROOT/source"
DERIVED_DATA="$BUILD_ROOT/derived-data"
OUTPUT_DIR="${1:-$ROOT_DIR/packages/host4_flutter_libretro/ios/Frameworks/RetroArchRuntime.xcframework}"

actual_commit="$(git -C "$RA_DIR" rev-parse HEAD)"
if [[ "$actual_commit" != "$EXPECTED_COMMIT" ]]; then
  echo "RetroArch commit mismatch: expected $EXPECTED_COMMIT, got $actual_commit" >&2
  exit 2
fi

rm -rf "$BUILD_ROOT"
mkdir -p "$BUILD_ROOT"
git -C "$RA_DIR" worktree add --detach "$WORKTREE" "$EXPECTED_COMMIT" >/dev/null
cleanup() {
  git -C "$RA_DIR" worktree remove --force "$WORKTREE" >/dev/null 2>&1 || true
}
trap cleanup EXIT

patch -d "$WORKTREE" -p1 < "$PATCH_FILE"
cp "$ROOT_DIR/packages/host4_flutter_libretro/native/host4_audio.h" "$WORKTREE/ui/drivers/"
xcodebuild \
  -workspace "$WORKTREE/pkg/apple/RetroArch.xcworkspace" \
  -scheme "RetroArch iOS Release" \
  -configuration Release \
  -sdk iphoneos \
  -destination "generic/platform=iOS" \
  -derivedDataPath "$DERIVED_DATA" \
  CODE_SIGNING_ALLOWED=NO \
  IPHONEOS_DEPLOYMENT_TARGET=15.0 \
  RA_IPHONEOS_DEPLOYMENT_TARGET=15.0 \
  GCC_SYMBOLS_PRIVATE_EXTERN=NO \
  DEAD_CODE_STRIPPING=NO \
  STRIP_INSTALLED_PRODUCT=NO \
  build

DYLIB="$DERIVED_DATA/Build/Products/Release-iphoneos/RetroArch.app/RetroArch"
STAGE="$BUILD_ROOT/RetroArchRuntime.framework"
rm -rf "$STAGE" "$OUTPUT_DIR"
mkdir -p "$STAGE/Headers" "$STAGE/Modules"
cp "$DYLIB" "$STAGE/RetroArchRuntime"
install_name_tool -id '@rpath/RetroArchRuntime.framework/RetroArchRuntime' "$STAGE/RetroArchRuntime"
cat > "$STAGE/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleExecutable</key><string>RetroArchRuntime</string>
<key>CFBundleIdentifier</key><string>com.host4.RetroArchRuntime</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>CFBundleName</key><string>RetroArchRuntime</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
</dict></plist>
PLIST
xcodebuild -create-xcframework \
  -framework "$STAGE" \
  -output "$OUTPUT_DIR"

echo "Built $OUTPUT_DIR from RetroArch $EXPECTED_COMMIT"
