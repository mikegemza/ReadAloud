#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
cache="${SWIFT_MODULE_CACHE:-$PWD/.build/cache}"
mkdir -p "$cache" .build
cache="$(cd "$cache" && pwd -P)"
xcrun swiftc -swift-version 6 -target "$(uname -m)-apple-macosx26.0" \
  -module-cache-path "$cache" Sources/{ReplyFilter,Region,OCR,Speech,Capture,Monitor,VoiceSettings,VoiceTable,MarkedReplies,MarkedCapture,FollowWatch,FollowCapture}.swift \
  Tests/Checks.swift Tests/MarkedChecks.swift Tests/FollowChecks.swift -o .build/Checks
.build/Checks "$@"
