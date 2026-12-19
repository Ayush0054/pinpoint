#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
scratch=$(mktemp -d "${TMPDIR:-/tmp}/pinpoint-checks.XXXXXXXX")
developer=$(xcode-select -p)
"$developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc" \
  -swift-version 5 -sdk "$developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk" \
  -module-cache-path "${SWIFT_MODULE_CACHE:-$scratch/modules}" -parse-as-library \
  Source/{Pinch,HandCamera,Marker,Gaze,PhysicalInput,PointingModel}.swift \
  Tests/PinpointTests.swift -o "$scratch/PinpointTests"
"$scratch/PinpointTests" "$@"
