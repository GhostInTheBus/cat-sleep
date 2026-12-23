#!/bin/bash
# Usage: ./build.sh [build|test|install]
set -euo pipefail
cd "$(dirname "$0")"
APP="build/Cat Sleep.app"

case "${1:-build}" in
test)
    mkdir -p build
    swiftc -swift-version 5 -parse-as-library \
        Sources/NoiseFloor.swift Sources/Controller.swift Tests/logic_test.swift -o build/logic_test
    build/logic_test
    ;;
build|install)
    rm -rf "$APP"
    mkdir -p "$APP/Contents/MacOS"
    clang -c -fobjc-arc -target arm64-apple-macos14.0 Sources/ObjCTry.m -o build/ObjCTry.o
    swiftc -swift-version 5 -O -target arm64-apple-macos14.0 -import-objc-header Sources/ObjCTry.h \
        Sources/*.swift build/ObjCTry.o -o "$APP/Contents/MacOS/CatSleep"
    cp Info.plist "$APP/Contents/Info.plist"
    codesign --force --sign - "$APP"
    echo "built $APP"
    if [ "${1:-build}" = install ]; then
        # A graceful quit lets Cat Sleep put the volume back at home first.
        osascript -e 'tell application "Cat Sleep" to quit' >/dev/null 2>&1 || pkill -x CatSleep || true
        ditto "$APP" "/Applications/Cat Sleep.app"
        echo "installed /Applications/Cat Sleep.app"
    fi
    ;;
*)
    echo "usage: $0 [build|test|install]" >&2
    exit 2
    ;;
esac
