#!/bin/bash
# Offline functional checks. No phone, media library or active mirror required.
set -eu
cd "$(dirname "$0")/.."
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
swiftc -swift-version 6 App/Scenes/PhoneShortcut.swift App/Scenes/AppSearchIndex.swift LocalPreview/ShortcutTest.swift -o "$T/shortcut"
"$T/shortcut"
swiftc -swift-version 6 App/Scenes/SearchFieldLocator.swift LocalPreview/SearchFieldTest.swift -o "$T/search"
"$T/search"
swiftc App/Scenes/RecentSwipe.swift App/Scenes/PadMotion.swift LocalPreview/SwipeTest.swift -o "$T/swipe"
"$T/swipe"
swiftc App/Scenes/PadMotion.swift LocalPreview/ScrollTest.swift -o "$T/scroll"
"$T/scroll"
bash LocalPreview/test_album_gallery.sh
bash LocalPreview/test_album_export.sh
bash LocalPreview/test_album_video.sh
bash LocalPreview/test_wireless.sh
for p in ADBKit ScrcpyClient DeviceDiscovery MirrorEngine; do
  swift test --package-path "Packages/$p"
done
swift build --package-path Packages/ADBKit
BIN="$(swift build --package-path Packages/ADBKit --show-bin-path)"
swiftc -O -I "$BIN/Modules" "$BIN"/{ADBKit,SharedModels}.build/*.swift.o App/ViewModels/AlbumService.swift LocalPreview/AlbumServiceTest.swift -lsqlite3 -o "$T/album"
"$T/album"
