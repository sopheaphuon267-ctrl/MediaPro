#!/usr/bin/env bash
set -e
flutter build linux --release
cp -r build/linux/x64/release/bundle/* ~/.local/share/mediapro/
chmod +x ~/.local/share/mediapro/mediapro_downloader
update-desktop-database ~/.local/share/applications 2>/dev/null || true
echo "Deployed MediaPro successfully."
