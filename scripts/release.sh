#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# builds a release and packs it as a .dmg in build/release.
#
# with a "Developer ID Application" certificate it is also notarized and stapled.
# store the notary login once:
#   xcrun notarytool store-credentials carrel --apple-id <id> --team-id <team>
#
# updates are signed with the key sparkle's generate_keys left in the keychain, whose public
# half is in Carrel/Info.plist. losing it strands installed copies, so back it up.
set -eu
cd "$(dirname "$0")/.."

out=build/release
derived=build/dd-release
app=$out/Carrel.app
rm -rf "$out"
mkdir -p "$out/dmg"

xcodebuild -project Carrel/Carrel.xcodeproj -scheme Carrel -configuration Release \
    -derivedDataPath "$derived" -archivePath "$out/Carrel.xcarchive" archive -quiet

if security find-identity -v -p codesigning | grep -q "Developer ID Application"; then
    signed=yes
    # exporting re-signs sparkle's helpers too, which notarization insists on
    plutil -create xml1 "$out/export.plist"
    plutil -insert method -string developer-id "$out/export.plist"
    xcodebuild -exportArchive -archivePath "$out/Carrel.xcarchive" -exportPath "$out" \
        -exportOptionsPlist "$out/export.plist" -quiet
else
    signed=no
    cp -R "$out/Carrel.xcarchive/Products/Applications/Carrel.app" "$app"
    # sparkle's helpers ship ad-hoc signed; match them to the app so updates can install
    identity=$(codesign -dvv "$app" 2>&1 | sed -n 's/^Authority=//p' | head -1)
    sparkle=$app/Contents/Frameworks/Sparkle.framework
    for part in XPCServices/Installer.xpc XPCServices/Downloader.xpc Autoupdate Updater.app; do
        codesign -f -s "$identity" -o runtime --preserve-metadata=entitlements "$sparkle/Versions/B/$part"
    done
    codesign -f -s "$identity" -o runtime "$sparkle"
    codesign -f -s "$identity" -o runtime --preserve-metadata=entitlements "$app"
fi
codesign --verify --deep --strict "$app"

version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist")
dmg=$out/Carrel-$version.dmg

cp -R "$app" "$out/dmg/"
ln -s /Applications "$out/dmg/Applications"
# the licenses of what is shipped travel with it
mkdir "$out/dmg/Licenses"
cp LICENSE "$out/dmg/Licenses/Carrel.txt"
for package in "$derived"/SourcePackages/checkouts/*; do
    for license in "$package"/LICENSE* "$package"/license*  "$package"/COPYING; do
        [ -f "$license" ] && cp "$license" "$out/dmg/Licenses/$(basename "$package").txt" && break
    done
done

# lay the window out in finder on a writable copy, then compress it. the layout is finder's
# own, so it needs a logged-in session and automation rights for the terminal.
rw=$out/rw.dmg
size=$(( $(du -sm "$out/dmg" | cut -f1) + 20 ))
hdiutil create -quiet -volname Carrel -srcfolder "$out/dmg" -format UDRW -size "${size}m" "$rw"
rm -rf "$out/dmg"
mkdir "$out/mnt"
hdiutil attach -quiet -readwrite -noverify -noautoopen -mountpoint "$out/mnt" "$rw"
mkdir "$out/mnt/.background"
cp scripts/dmg/background.tiff "$out/mnt/.background/background.tiff"
# finder names a disk after its mount folder, so address it by path rather than by name
osascript - "$out/mnt" <<'APPLESCRIPT'
on run argv
    tell application "Finder"
        set d to disk of (POSIX file (item 1 of argv) as alias)
        open d
        set w to container window of d
        set current view of w to icon view
        set toolbar visible of w to false
        set statusbar visible of w to false
        set bounds of w to {100, 100, 640, 480}
        set opts to icon view options of w
        set arrangement of opts to not arranged
        set icon size of opts to 128
        set background picture of opts to file ".background:background.tiff" of d
        set position of item "Carrel.app" of w to {140, 180}
        set position of item "Applications" of w to {400, 180}
        update d without registering applications
        delay 2
        close w
    end tell
end run
APPLESCRIPT
sync
hdiutil detach -quiet "$out/mnt" || hdiutil detach -quiet -force "$out/mnt"
hdiutil convert -quiet "$rw" -format UDZO -imagekey zlib-level=9 -o "$dmg"
rm -f "$rw"
rmdir "$out/mnt"

if [ $signed = yes ]; then
    xcrun notarytool submit "$dmg" --keychain-profile carrel --wait
    xcrun stapler staple "$dmg"
    spctl --assess --type open --context context:primary-signature -v "$dmg"
else
    echo "warning: no Developer ID certificate, so this build is not notarized."
    echo "another mac will block it until allowed in System Settings, Privacy & Security."
fi

# the feed installed copies read, from the latest github release
mkdir "$out/feed"
cp "$dmg" "$out/feed/"
"$derived"/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast \
    --download-url-prefix "https://github.com/saad-mh/carrel/releases/download/v$version/" \
    -o "$out/appcast.xml" "$out/feed"
rm -rf "$out/feed"

(cd "$out" && shasum -a 256 "$(basename "$dmg")" | tee "$(basename "$dmg").sha256")

echo "to publish: gh release create v$version $dmg $dmg.sha256 $out/appcast.xml"
