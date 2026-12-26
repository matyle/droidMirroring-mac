#!/usr/bin/env bash
# Optional Android helper. A Mac without an Android SDK can still export originals.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
lib=
d8=
for jar in "$sdk"/platforms/android-[0-9][0-9]/android.jar; do
  version="${jar%/android.jar}"
  if [[ -f "$jar" && "${version##*-}" -ge 29 ]]; then lib="$jar"; fi
done
for tool in "$sdk"/build-tools/[0-9][0-9].[0-9].[0-9]/d8; do
  if [[ -x "$tool" ]]; then d8="$tool"; fi
done
out="$root/App/Resources/AlbumThumb.jar"
if [[ -z "$lib" || -z "$d8" ]] || ! javac -version >/dev/null 2>&1; then
  echo "Skipping album thumbnails (requires Android SDK 29+, d8 and a JDK)."
  exit 0
fi
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
javac --release 11 -cp "$lib" -d "$tmp" "$root/Helpers/AlbumThumb.java"
"$d8" --lib "$lib" --min-api 23 --output "$tmp/AlbumThumb.jar" "$tmp"/AlbumThumb*.class
mv "$tmp/AlbumThumb.jar" "$out"
