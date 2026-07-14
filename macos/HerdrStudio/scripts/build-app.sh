#!/bin/sh
set -eu

PACKAGE_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
REPOSITORY_ROOT=$(CDPATH= cd -- "$PACKAGE_ROOT/../.." && pwd)
DIST_DIR="$PACKAGE_ROOT/dist"
APP_BUNDLE="$DIST_DIR/Herdr Studio.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
BUILD_ROOT="${TMPDIR:-/tmp}/herdr-studio-build-${UID:-$(id -u)}"

cleanup() {
    rm -rf -- "$BUILD_ROOT"
}
trap cleanup EXIT HUP INT TERM

if ! command -v swift >/dev/null 2>&1; then
    echo "error: Swift 6 / Xcode 16 or newer is required" >&2
    exit 1
fi
if [ ! -f "$PACKAGE_ROOT/Resources/Info.plist" ]; then
    echo "error: missing Resources/Info.plist" >&2
    exit 1
fi
if [ ! -f "$REPOSITORY_ROOT/LICENSE" ]; then
    echo "error: missing repository LICENSE" >&2
    exit 1
fi
if [ ! -f "$PACKAGE_ROOT/Resources/SwiftTerm-LICENSE.txt" ]; then
    echo "error: missing SwiftTerm license" >&2
    exit 1
fi

rm -rf -- "$BUILD_ROOT" "$DIST_DIR"
mkdir -p -- "$BUILD_ROOT/clang-cache" "$CONTENTS_DIR/MacOS" "$CONTENTS_DIR/Resources"

export CLANG_MODULE_CACHE_PATH="$BUILD_ROOT/clang-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$BUILD_ROOT/clang-cache"

swift build \
    --package-path "$PACKAGE_ROOT" \
    --configuration release \
    --disable-sandbox \
    --scratch-path "$BUILD_ROOT/swift-build" \
    --cache-path "$BUILD_ROOT/swift-cache"

BIN_DIR=$(swift build \
    --package-path "$PACKAGE_ROOT" \
    --configuration release \
    --disable-sandbox \
    --scratch-path "$BUILD_ROOT/swift-build" \
    --cache-path "$BUILD_ROOT/swift-cache" \
    --show-bin-path)
RELEASE_BINARY="$BIN_DIR/HerdrStudio"

if [ ! -x "$RELEASE_BINARY" ]; then
    echo "error: release executable was not produced at $RELEASE_BINARY" >&2
    exit 1
fi

cp -- "$RELEASE_BINARY" "$DIST_DIR/HerdrStudio"
cp -- "$RELEASE_BINARY" "$CONTENTS_DIR/MacOS/HerdrStudio"
chmod 0755 "$DIST_DIR/HerdrStudio" "$CONTENTS_DIR/MacOS/HerdrStudio"
cp -- "$PACKAGE_ROOT/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
cp -- "$REPOSITORY_ROOT/LICENSE" "$CONTENTS_DIR/Resources/LICENSE.txt"
cp -- "$PACKAGE_ROOT/NOTICE" "$CONTENTS_DIR/Resources/NOTICE.txt"
cp -- "$PACKAGE_ROOT/Resources/SwiftTerm-LICENSE.txt" "$CONTENTS_DIR/Resources/SwiftTerm-LICENSE.txt"

# Refresh the local ad-hoc signature after assembling bundle resources. Swift's
# linker signs the executable before those resources exist, which leaves an
# otherwise runnable bundle failing codesign verification.
codesign --force --sign - "$DIST_DIR/HerdrStudio"
codesign --force --deep --sign - "$APP_BUNDLE"

plutil -lint "$CONTENTS_DIR/Info.plist" >/dev/null
if [ "$(plutil -extract CFBundlePackageType raw "$CONTENTS_DIR/Info.plist")" != "APPL" ]; then
    echo "error: application bundle has an invalid package type" >&2
    exit 1
fi
if [ "$(plutil -extract CFBundleExecutable raw "$CONTENTS_DIR/Info.plist")" != "HerdrStudio" ]; then
    echo "error: application bundle executable does not match Info.plist" >&2
    exit 1
fi
case "$(file -b "$CONTENTS_DIR/MacOS/HerdrStudio")" in
    *Mach-O*) ;;
    *)
        echo "error: application bundle does not contain a Mach-O executable" >&2
        exit 1
        ;;
esac
codesign --verify --deep --strict "$APP_BUNDLE"

echo "Built release executable: $DIST_DIR/HerdrStudio"
echo "Built application bundle: $APP_BUNDLE"
echo "The bundle is ad-hoc signed for local verification and is not notarized."
