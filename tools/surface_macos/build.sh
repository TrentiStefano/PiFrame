#!/usr/bin/env bash
# Builds the probe with Apple's Command Line Tools; Xcode is not needed. Two copies: a plain one, and one in Apple's
# App Sandbox without the entitlement to open connections.
set -euo pipefail
cd "$(dirname "$0")"
rm -rf bin
for name in SurfaceProbe SurfaceProbeSandboxed; do
  app="bin/$name.app/Contents"
  mkdir -p "$app/MacOS"
  cat > "$app/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>SurfaceProbe</string>
<key>CFBundleIdentifier</key><string>dev.piframe.$name</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
</dict></plist>
PLIST
done
plain=bin/SurfaceProbe.app
sandboxed=bin/SurfaceProbeSandboxed.app
swiftc -swift-version 5 -O -target "$(uname -m)-apple-macos12.0" main.swift VisualSurface.swift -o "$plain/Contents/MacOS/SurfaceProbe"
cp "$plain/Contents/MacOS/SurfaceProbe" "$sandboxed/Contents/MacOS/"
codesign --force --sign - "$plain"
codesign --force --sign - --entitlements entitlements/no-network.plist "$sandboxed"
