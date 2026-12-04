#!/bin/sh
# Build a separate, self-contained Apple silicon app. Does not upload anything.
set -eu
PROJECT_DIR=$(CDPATH= cd -P "$(dirname "$0")/.." && pwd)
cd "$PROJECT_DIR"
BUILD_DIR="$PROJECT_DIR/desktop_app/.build"
RELEASE_DIR="$PROJECT_DIR/desktop_app/releases"
APP_DIR="$RELEASE_DIR/Connect Four.app"
export PYTHONPATH="$PROJECT_DIR/desktop_app/.build-tools"
export PYINSTALLER_CONFIG_DIR="$BUILD_DIR/cache"
mkdir -p "$BUILD_DIR" "$RELEASE_DIR"
if [ "$(uname -m)" != arm64 ]; then
    echo 'This release script requires an Apple silicon Mac.' >&2
    exit 1
fi
if ! .venv/bin/python -B -m PyInstaller --version >/dev/null 2>&1; then
    echo 'Install build tooling: .venv/bin/python -m pip install --target desktop_app/.build-tools pyinstaller==6.22.3' >&2
    exit 1
fi
.venv/bin/python -B -m PyInstaller --noconfirm --onedir --console \
    --name ConnectFourAI --target-arch arm64 --paths "$PROJECT_DIR" \
    --distpath "$BUILD_DIR/dist" --workpath "$BUILD_DIR/work" --specpath "$BUILD_DIR" \
    --exclude-module tkinter --copy-metadata torch --copy-metadata numpy --copy-metadata joblib \
    --add-data "$PROJECT_DIR/models/connect4_cnn.pt:models" \
    --add-data "$PROJECT_DIR/models/connect4_linear.joblib:models" \
    --add-data "$PROJECT_DIR/models/connect4_logistic.joblib:models" \
    desktop_app/inference_worker.py
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources/runtime"
xcrun swiftc -swift-version 5 -target arm64-apple-macosx14.0 \
    -module-cache-path "$BUILD_DIR/swift-cache" -O desktop_app/native/ConnectFour.swift \
    -o "$BUILD_DIR/ConnectFour" -framework AppKit
"$BUILD_DIR/ConnectFour" --self-test
cp "$BUILD_DIR/ConnectFour" "$APP_DIR/Contents/MacOS/ConnectFour"
cp desktop_app/resources/Info.plist "$APP_DIR/Contents/Info.plist"
cp desktop_app/resources/ConnectFour.icns "$APP_DIR/Contents/Resources/ConnectFour.icns"
# Replace only generated runtime output from a previous build.
rm -rf "$APP_DIR/Contents/Resources/runtime/ConnectFourAI"
ditto "$BUILD_DIR/dist/ConnectFourAI" "$APP_DIR/Contents/Resources/runtime/ConnectFourAI"
.venv/bin/python -B desktop_app/prepare_release.py "$APP_DIR"
if [ -f "$PROJECT_DIR/LICENSE" ]; then
    cp "$PROJECT_DIR/LICENSE" "$APP_DIR/Contents/Resources/LICENSE.txt"
fi
cp "$PROJECT_DIR/README.md" "$APP_DIR/Contents/Resources/README.md"
CONNECT_FOUR_TEST_WORKER="$APP_DIR/Contents/Resources/runtime/ConnectFourAI/ConnectFourAI" \
    .venv/bin/python -B -m unittest discover -s desktop_app -p test_native_worker.py -v
# Local ad-hoc signature only; Developer ID signing/notarization is separate.
codesign --force --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_DIR/Contents/Info.plist")
archive="ConnectFour-${version}-macOS-arm64.zip"
ditto -c -k --norsrc --noextattr --noqtn --noacl --keepParent "$APP_DIR" "$RELEASE_DIR/$archive"
(cd "$RELEASE_DIR" && shasum -a 256 "$archive" > SHA256.txt)
printf '%s\n' "Created $RELEASE_DIR/$archive" \
    'Local test build. Not Developer ID signed or notarized.'
