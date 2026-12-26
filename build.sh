#!/bin/sh
# Usage: SIGN_ID=<codesigning identity> ./build.sh
# A real identity keeps privacy grants across rebuilds; ad-hoc ("-") does not.
set -eu
cd "$(dirname "$0")"
app=build/TVRemoteMapper.app
mkdir -p "$app/Contents/MacOS"
cp src/Info.plist "$app/Contents/Info.plist"
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macosx14.2" \
  -o "$app/Contents/MacOS/TVRemoteMapper" src/*.swift
codesign --force --sign "${SIGN_ID:--}" "$app"
echo "built $app"
