#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d)
trap 'if [ -f "$T/check" ]; then unlink "$T/check"; fi; rmdir "$T"' EXIT
swift build --package-path Packages/DeviceDiscovery >/dev/null
bin=$(swift build --package-path Packages/DeviceDiscovery --show-bin-path)
swiftc -parse-as-library -swift-version 5 -target "$(uname -m)"-apple-macos15.0 -I "$bin" -I "$bin/Modules" "$bin"/{SharedModels,ADBKit,DeviceDiscovery}.build/*.swift.o App/Scenes/PairingWindow.swift App/Scenes/PairingSheet.swift LocalPreview/WirelessTest.swift -o "$T/check"
"$T/check"
