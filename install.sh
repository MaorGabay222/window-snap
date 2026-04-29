#!/bin/bash
# ============================================================
# WindowSnap — install script
# Run once:  bash ~/window-snap/install.sh
# ============================================================

set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
BINARY="$DIR/window-snap"
PLIST="$HOME/Library/LaunchAgents/com.windowsnap.plist"

echo ""
echo "==> Compiling WindowSnap..."
swiftc "$DIR/main.swift" -o "$BINARY" -O
echo "    Binary: $BINARY"

echo ""
echo "==> Installing LaunchAgent (auto-start on login)..."
mkdir -p "$HOME/Library/LaunchAgents"
cat > "$PLIST" << PLISTEOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.windowsnap</string>
    <key>ProgramArguments</key>
    <array>
        <string>$BINARY</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>StandardOutPath</key>
    <string>/tmp/window-snap.log</string>
    <key>StandardErrorPath</key>
    <string>/tmp/window-snap.log</string>
</dict>
</plist>
PLISTEOF

echo ""
echo "==> Signing binary (prevents Accessibility permission reset)..."
codesign --force --sign - "$BINARY"

echo "==> Starting WindowSnap..."
# Unload previous version if running
launchctl unload "$PLIST" 2>/dev/null || true
launchctl load "$PLIST"

echo ""
echo "╔══════════════════════════════════════════════════════════════╗"
echo "║  WindowSnap installed!                                       ║"
echo "║                                                              ║"
echo "║  One manual step required:                                   ║"
echo "║  System Settings → Privacy & Security → Accessibility        ║"
echo "║  → click (+) → add the 'window-snap' binary                  ║"
echo "║    (it lives at: $BINARY)"
echo "║                                                              ║"
echo "║  Shortcuts:                                                  ║"
echo "║    fn+ctrl+←   snap left half  / move to left monitor        ║"
echo "║    fn+ctrl+→   snap right half / move to right monitor       ║"
echo "║    fn+ctrl+↑   maximize        / enter macOS fullscreen      ║"
echo "║    fn+ctrl+↓   restore center                                ║"
echo "╚══════════════════════════════════════════════════════════════╝"
echo ""
