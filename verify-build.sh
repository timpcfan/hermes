#!/bin/bash
# Verify master-lzt App builds (Mac + iOS sim), waiting for the machine perf lock first.
set -u
cd /Users/timpcfan/workspace/hermesapp-master-lzt
L=~/.cache/hermesapp-perf/perf-lock.sh
S=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER=)
mkdir -p build
echo "waiting for perf lock-free $(date +%T)"
"$L" wait-free master-lzt-verify
echo "mac build start $(date +%T)"
xcodebuild -project Hermes.xcodeproj -scheme Hermes -configuration Debug -destination 'platform=macOS' -derivedDataPath build/DD-mac "${S[@]}" build > build/mac-build.log 2>&1
echo "mac rc=$? $(date +%T)"
"$L" wait-free master-lzt-verify
echo "ios build start $(date +%T)"
xcodebuild -project Hermes.xcodeproj -scheme Hermes -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath build/DD-ios "${S[@]}" build > build/ios-build.log 2>&1
echo "ios rc=$? $(date +%T)"
grep -hE "BUILD (SUCCEEDED|FAILED)" build/mac-build.log build/ios-build.log
echo "== our-code warnings (should be empty) =="
grep -hE ': warning:' build/mac-build.log build/ios-build.log | grep -E '/(App|Packages|Push)/' | sort -u | head
echo "done $(date +%T)"
