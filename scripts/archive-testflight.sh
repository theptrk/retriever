#!/bin/zsh
set -euo pipefail
repo_root="${0:A:h:h}"
cd "$repo_root"
: "${RETRIEVER_TEAM_ID:?Set RETRIEVER_TEAM_ID to your Apple Developer team ID}"
xcodegen generate
xcodebuild -project Retriever.xcodeproj -scheme Retriever -configuration Release \
  -destination 'generic/platform=macOS' -archivePath dist/Retriever-0.2.2-5-signed.xcarchive \
  DEVELOPMENT_TEAM="$RETRIEVER_TEAM_ID" -allowProvisioningUpdates archive
