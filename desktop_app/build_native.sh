#!/bin/sh
set -eu
PROJECT_DIR=$(CDPATH= cd -P "$(dirname "$0")/.." && pwd)
BUILD_DIR=$(mktemp -d "${TMPDIR:-/tmp}/connectfour-build.XXXXXX")
trap 'rm -rf "$BUILD_DIR"' EXIT HUP INT TERM
BUILD_ARCH=$(/usr/bin/uname -m)
APP_DIR="$PROJECT_DIR/Connect Four.app"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
xcrun swiftc -swift-version 5 -target "$BUILD_ARCH-apple-macosx13.0" -module-cache-path "$BUILD_DIR/cache" -O "$PROJECT_DIR/desktop_app/native/ConnectFour.swift" -o "$BUILD_DIR/ConnectFour" -framework AppKit
"$BUILD_DIR/ConnectFour" --self-test
cp "$PROJECT_DIR/desktop_app/resources/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$PROJECT_DIR/desktop_app/resources/ConnectFour.icns" "$APP_DIR/Contents/Resources/ConnectFour.icns"
cp "$BUILD_DIR/ConnectFour" "$APP_DIR/Contents/MacOS/ConnectFour.new"
chmod +x "$APP_DIR/Contents/MacOS/ConnectFour.new"
mv "$APP_DIR/Contents/MacOS/ConnectFour.new" "$APP_DIR/Contents/MacOS/ConnectFour"
codesign --force --sign - "$APP_DIR"
codesign --verify --strict "$APP_DIR"
printf '%s\n' 'Built Connect Four.app. Keep it beside desktop_app and .venv for local development.'
