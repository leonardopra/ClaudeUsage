#!/bin/bash
set -e

APP_NAME="ClaudeUsage"
SRC="Sources"
BUILD_DIR="build"
APP_PATH="$BUILD_DIR/$APP_NAME.app"

echo "🔨 Compilazione in corso..."

mkdir -p "$BUILD_DIR"

# Compila per Apple Silicon
swiftc \
    -framework AppKit \
    -framework WebKit \
    -framework Foundation \
    -target arm64-apple-macos12.0 \
    "$SRC"/main.swift \
    "$SRC"/AppDelegate.swift \
    "$SRC"/UsageFetcher.swift \
    "$SRC"/StatusBarManager.swift \
    -o "$BUILD_DIR/${APP_NAME}_arm64"

# Compila per Intel
swiftc \
    -framework AppKit \
    -framework WebKit \
    -framework Foundation \
    -target x86_64-apple-macos12.0 \
    "$SRC"/main.swift \
    "$SRC"/AppDelegate.swift \
    "$SRC"/UsageFetcher.swift \
    "$SRC"/StatusBarManager.swift \
    -o "$BUILD_DIR/${APP_NAME}_x86"

# Unifica in binario universale
lipo -create -output "$BUILD_DIR/$APP_NAME" \
    "$BUILD_DIR/${APP_NAME}_arm64" \
    "$BUILD_DIR/${APP_NAME}_x86"

rm "$BUILD_DIR/${APP_NAME}_arm64" "$BUILD_DIR/${APP_NAME}_x86"

echo "📦 Creazione bundle .app..."

mkdir -p "$APP_PATH/Contents/MacOS"
mkdir -p "$APP_PATH/Contents/Resources"

cp "$BUILD_DIR/$APP_NAME" "$APP_PATH/Contents/MacOS/$APP_NAME"
cp Info.plist             "$APP_PATH/Contents/Info.plist"

# Rendi eseguibile
chmod +x "$APP_PATH/Contents/MacOS/$APP_NAME"

echo ""
echo "✅ Build completata: $APP_PATH"
echo ""
echo "Per avviare:"
echo "   open $APP_PATH"
echo ""
echo "Per installare in /Applications:"
echo "   cp -r $APP_PATH /Applications/"
