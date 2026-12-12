#!/bin/zsh
set -euo pipefail

repo_root="${0:A:h:h}"
cd "$repo_root"
swift build -c release

app_dir="$repo_root/dist/Retriever.app"
mkdir -p "$app_dir/Contents/MacOS"
cp ".build/release/Retriever" "$app_dir/Contents/MacOS/Retriever"
cat > "$app_dir/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>Retriever</string>
  <key>CFBundleIdentifier</key><string>dev.retriever.app</string>
  <key>CFBundleName</key><string>Retriever</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.4.0</string>
  <key>CFBundleVersion</key><string>7</string>
  <key>NSDownloadsFolderUsageDescription</key><string>Retriever indexes filenames in Downloads so you can find and open them.</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$app_dir"
echo "$app_dir"
