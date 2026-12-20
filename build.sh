#!/bin/zsh
set -eu
cd "${0:A:h}"
target="$(uname -m)-apple-macosx14.0"
mkdir -p build/module-cache build/TableType.iconset
stage="$(mktemp -d "$PWD/build/package.XXXXXXXX")"
bundle="$stage/TableType.app"
app="$bundle/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
swiftc -swift-version 5 -target "$target" -module-cache-path build/module-cache -O -whole-module-optimization Sources/*.swift -o build/TableType
if [[ ! -e Resources/TableType.icns || Resources/Icon.swift -nt Resources/TableType.icns ]]; then
  swift -module-cache-path build/module-cache Resources/Icon.swift build/TableType.iconset
  iconutil -c icns build/TableType.iconset -o Resources/TableType.icns
fi
cp Resources/TableType.icns "$app/Resources/"
cp Resources/{Lexicon.tsv,Pairs.tsv,Lexicon-LICENSE.txt} "$app/Resources/"
cp Resources/Info.plist "$app/Info.plist"
cp build/TableType "$app/MacOS/TableType"
plutil -lint "$app/Info.plist"
codesign --force --sign - --timestamp=none --identifier local.tabletype.desktop "$bundle"
codesign --verify --strict --verbose=2 "$bundle"
if [[ -d TableType.app ]]; then
  mv TableType.app "$stage/Previous.app"
fi
if ! mv "$bundle" TableType.app; then
  if [[ -d "$stage/Previous.app" ]]; then mv "$stage/Previous.app" TableType.app; fi
  exit 1
fi
echo "Ready at $PWD/TableType.app"
