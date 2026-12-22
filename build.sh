#!/bin/zsh
# Build the app, install locally and optionally package a universal release.
set -euo pipefail
here=${0:A:h}
cd "$here"
config=release
architectures=()
package=0
launch=0
for option in "$@"; do
  case "$option" in
    --debug) config=debug ;;
    --zip) package=1; architectures=(--arch arm64 --arch x86_64) ;;
    --open) launch=1 ;;
    *) echo "Usage: ./build.sh [--debug | --zip] [--open]"; exit 1 ;;
  esac
done
if (( package )) && [[ "$config" == debug ]]; then echo "Use a release build for distribution."; exit 1; fi

scratch="$HOME/Library/Developer/Dust/build"
params=(-c "$config" --scratch-path "$scratch" "${architectures[@]}" -Xlinker -rpath -Xlinker '@executable_path/../Frameworks')
swift build "${params[@]}"
bin=$(swift build "${params[@]}" --show-bin-path)/Dust
if (( package )); then archs=$(lipo -archs "$bin"); [[ "$archs" == *arm64* && "$archs" == *x86_64* ]] || exit 1; fi
[[ -x "$bin" ]] || exit 1
car=Resources/Assets.car
if [[ ! -f "$car" || ! -f Resources/AppIcon.icns || -n "$(find Icon/AppIcon.icon -newer "$car" -print -quit)" ]]; then
  tools/make_icon.sh
fi

mkdir -p "$HOME/Applications"
work=$(mktemp -d "$HOME/Applications/.Dust.XXXXXX")
trap 'rm -rf "$work"' EXIT
app="$work/Dust.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
cp -X "$bin" "$app/Contents/MacOS/Dust"
if [[ "$(otool -l "$app/Contents/MacOS/Dust")" == *"path ${bin:h}/PackageFrameworks (offset "* ]]; then
  install_name_tool -delete_rpath "${bin:h}/PackageFrameworks" "$app/Contents/MacOS/Dust"
fi
cp -X "$car" Resources/AppIcon.icns "$app/Contents/Resources/"
sparkle="$scratch/artifacts/sparkle/Sparkle"
framework="$app/Contents/Frameworks/Sparkle.framework"
ditto "$sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$framework"
cp -X "$sparkle/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
sed -e "s/__BUILD__/$(date +%Y%m%d%H%M)/" Info.plist.in > "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
if [[ "${SIGN_IDENTITY:--}" == - ]]; then
  codesign --force --sign - "$app"
else
  for helper in "$framework/Versions/B/XPCServices/"*.xpc "$framework/Versions/B/Updater.app" "$framework/Versions/B/Autoupdate" "$framework" "$app"; do
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$helper"
  done
fi
codesign --verify --strict --deep "$app"

target="$HOME/Applications/Dust.app"
if [[ -e "$target" ]]; then
  [[ ! -L "$target" && "$(plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist")" == dev.nodeless.Dust ]] || exit 1
  mv "$target" "$work/previous.app"
fi
if ! mv "$app" "$target"; then
  [[ ! -d "$work/previous.app" ]] || mv "$work/previous.app" "$target"
  exit 1
fi
echo "Installed $target"

if (( package )); then
  mkdir -p dist
  version=$(plutil -extract CFBundleShortVersionString raw "$target/Contents/Info.plist")
  archive="dist/Dust-$version-macOS-universal.zip"
  ditto -c -k --keepParent --norsrc "$target" "$work/Dust.zip"
  ditto -x -k "$work/Dust.zip" "$work/check"
  codesign --verify --strict --deep "$work/check/Dust.app"
  mv "$work/Dust.zip" "$archive"
  shasum -a 256 "$archive"
fi
if (( launch )); then open "$target"; fi
