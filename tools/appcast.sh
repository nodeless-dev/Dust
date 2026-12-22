#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"

version=$(plutil -extract CFBundleShortVersionString raw Info.plist.in)
archive="Dust-$version-macOS-universal.zip"
[[ -f "dist/$archive" ]] || { echo "Run ./build.sh --zip first."; exit 1; }
sparkle="$HOME/Library/Developer/Dust/build/artifacts/sparkle/Sparkle/bin"
account=dev.nodeless.Dust
expected=$(plutil -extract SUPublicEDKey raw Info.plist.in)
[[ "$("$sparkle/generate_keys" --account "$account" -p)" == "$expected" ]] || { echo "The release signing key does not match Dust."; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "dist/$archive" "$work/"
if (( $# > 0 )); then cp "$1" "$work/${archive%.zip}.md"; fi
"$sparkle/generate_appcast" --account "$account" --maximum-deltas 0 --embed-release-notes \
  --download-url-prefix "https://github.com/nodeless-dev/Dust/releases/download/v$version/" \
  --link "https://github.com/nodeless-dev/Dust/releases/latest" "$work"
"$sparkle/sign_update" --account "$account" --verify "$work/appcast.xml"
mv "$work/appcast.xml" dist/appcast.xml
