#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
result=.build/test.xcresult
rm -rf "$result"
xcodebuild -project Fanner.xcodeproj -scheme Fanner -configuration Debug \
    -destination 'platform=macOS' -derivedDataPath .build/Xcode -resultBundlePath "$result" test
# Fails when the tests cover less of the fan logic than recorded. After adding tests,
# raise the level with: python3 -I scripts/coverage-gate.py .build/test.xcresult --record
python3 -I scripts/coverage-gate.py "$result"
