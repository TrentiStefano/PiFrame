#!/usr/bin/env bash
# Builds the app with the prototype inside, to bin/Preview.app. It needs Xcode. The app's window class is extended for
# the build only and restored afterwards, whatever happens.
set -euo pipefail
cd "$(dirname "$0")"
here=$PWD
app=../../apps/pi_frame
window=$app/macos/Runner/MainFlutterWindow.swift
git diff --quiet -- "$window" || { echo "$window has changes" >&2; exit 1; }
mkdir -p bin
trap 'cd "$here" && git checkout --quiet -- "$window"' EXIT
{
  awk '{ print } /RegisterGeneratedPlugins\(registry/ { print "    PreviewBridge.register(flutterViewController)" }' "$window"
  cat VisualSurface.swift PreviewBridge.swift
  echo 'let previewPages: [String: String] = ['
  for page in canvas.html canvas.js document.js; do
    echo "  \"$page\": String(decoding: Data(base64Encoded: \"$(base64 < "../../apps/surface_host_windows/web/$page" | tr -d '\n')\")!, as: UTF8.self),"
  done
  echo ']'
} > bin/window.swift
grep -q 'PreviewBridge.register' bin/window.swift
cp bin/window.swift "$window"
(cd "$app" && flutter build macos --release --target tool/macos_visual_probe/main.dart)
rm -rf bin/Preview.app
cp -R "$app/build/macos/Build/Products/Release/pi_frame.app" bin/Preview.app
# As the DMG is signed: without the App Sandbox of the build.
codesign --force --deep --sign - bin/Preview.app
swiftc -swift-version 5 -O test/clicker.swift -o bin/clicker
