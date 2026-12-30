#!/bin/zsh
set -eu
cd "$(dirname "$0")"
compiler="${LOVE_COMPILER:-lovec}"
export BUILD_DIR="${BUILD_DIR:-$(mktemp -d "${TMPDIR:-/tmp}/love-menus.XXXXXX")}"
export BLOOD_CC="$PWD/clang-sonoma" MACOSX_DEPLOYMENT_TARGET=14.0 BLOOD_JOBS=4
export BLOOD_DB="$BUILD_DIR/db" BLOOD_CACHE_DIR="$BUILD_DIR/cache"
out="${OUTPUT_DIR:-$PWD/..}"
app="$BUILD_DIR/Love Menus.app"
bin="$app/Contents/MacOS/LoveMenus"
mkdir -p "$BUILD_DIR/mac" "$app/Contents/MacOS" "$app/Contents/Resources" "$out"
for src in mac/*.m; do
  obj="$BUILD_DIR/mac/${src:t:r}.o"
  if [[ ! -f "$obj" || "$src" -nt "$obj" || mac/Host.h -nt "$obj" ]]; then
    xcrun clang -fobjc-arc -fblocks -O2 -Wall -Wextra -Wno-unused-parameter -c "$src" -o "$obj"
  fi
done
if [[ ${1:-} == test ]]; then exec "$compiler" test menus core --offline; fi
"$compiler" build menus.main --offline --release --opt 2 -o "$bin"
mv "$bin.love-map.json" "$app/Contents/Resources/LoveMenus.love-map.json"
cp Info.plist "$app/Contents/"
cp LICENSE THIRD-PARTY-NOTICES.md UNICODE-LICENSE.txt "$app/Contents/Resources/"
if [[ -f Menus.icns ]]; then cp Menus.icns "$app/Contents/Resources/"; fi
if [[ -n ${SIGN_ID:-} ]]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$app"
else
  codesign --force --options runtime --timestamp=none --sign - "$app"
fi
codesign --verify --strict --deep "$app"
ditto "$app" "$out/Love Menus.app"
codesign --verify --strict --deep "$out/Love Menus.app"
