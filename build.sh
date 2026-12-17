#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="AgentSwitch.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp gemini_tool.py "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>AgentSwitch</string>
<key>CFBundleIdentifier</key><string>local.agentswitch.desktop</string>
<key>CFBundleName</key><string>AgentSwitch</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
swiftc -module-cache-path "$TMPDIR/agentswitch-cache" -swift-version 6 Profiles.swift Shared.swift Gemini.swift ProfileNameDialog.swift AgentSwitch.swift -o "$app/Contents/MacOS/AgentSwitch"
codesign --force --sign - "$app"
