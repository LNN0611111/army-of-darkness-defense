#!/bin/zsh
# Usage: GODOT=/path/to/Godot zsh Tools/build-mac-ios.zsh NEW_OUTPUT_DIR
set -euo pipefail
base=${0:A:h:h}
if (( $# != 1 ));then echo "Supply a NEW output directory outside the handoff."; exit 2;fi
out=${1:A}
if [[ -e "$out" || "$out" == "$base" || "$out" == "$base"/* ]]; then
  echo "Use an unused output directory outside the handoff."; exit 2
fi
g=${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}
[[ -x "$g" ]] || { echo "Set GODOT to the Godot 4.7.2 executable"; exit 2; }
mkdir -p "$out"/{ios,package/Payload,volume,release}
# Only expose the export templates to this isolated build home.
templates=${AOD_TEMPLATES:-"$HOME/Library/Application Support/Godot/export_templates/4.7.2.stable"}
test -f "$templates/ios.zip" && test -f "$templates/macos.zip" || { echo "Install matching Godot templates or set AOD_TEMPLATES"; exit 2; }
mkdir -p "$out/home/Library/Application Support/Godot/export_templates"
ln -s "${templates:A}" "$out/home/Library/Application Support/Godot/export_templates/4.7.2.stable"
export HOME="$out/home"
export CFFIXED_USER_HOME="$out/home"
rsync -a --exclude='.godot' --exclude='.DS_Store' "$base/Project/source/" "$out/source/"
"$g" --headless --path "$out/source" --import
"$g" --headless --path "$out/source" --export-release "macOS" "$out/release/AOD Final.app"
"$g" --headless --path "$out/source" --export-release "iOS" "$out/ios/AODRebuild2.xcodeproj"
app="$out/release/AOD Final.app"
test -s "$out/ios/AODRebuild2.pck"
test -s "$app/Contents/Resources/AOD Final.pck"
xattr -cr "$app"
codesign --force --deep --sign - --timestamp=none "$app"
codesign --verify --deep --strict "$app"
ditto "$app" "$out/volume/AOD Final.app"
cd "$out/ios"
cp "$base/Tools/ios/Launch Screen.storyboard" AODRebuild2/
plutil -replace CADisableMinimumFrameDurationOnPhone -bool YES AODRebuild2/AODRebuild2-Info.plist
plutil -replace CFBundleDisplayName -string "AOD Final" AODRebuild2/AODRebuild2-Info.plist
xcodebuild -project AODRebuild2.xcodeproj -scheme AODRebuild2 -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$out/Derived" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY='' DEVELOPMENT_TEAM='' COMPILER_INDEX_STORE_ENABLE=NO build
ditto "$out/Derived/Build/Products/Release-iphoneos/AODRebuild2.app" "$out/package/Payload/AODRebuild2.app"
cd "$out/package"
ditto -c -k --norsrc --keepParent Payload "$out/release/AOD Final.ipa"
unzip -tq "$out/release/AOD Final.ipa"
hdiutil makehybrid -hfs -hfs-volume-name "AOD Final" -o "$out/AOD-hfs.iso" "$out/volume"
hdiutil convert "$out/AOD-hfs.iso.dmg" -format UDZO -o "$out/release/AOD Final.dmg"
hdiutil verify "$out/release/AOD Final.dmg"
cd "$out/release"
shasum -a 256 *.ipa *.dmg 'AOD Final.app/Contents/Resources/AOD Final.pck' > SHA256.txt
shasum -a 256 -c SHA256.txt
