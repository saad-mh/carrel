#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# builds a release and packs it as a .dmg in build/release.
#
# with a "Developer ID Application" certificate it is also notarized and stapled.
# store the notary login once:
#   xcrun notarytool store-credentials carrel --apple-id <id> --team-id <team>
#
# for updates, once: run sparkle's generate_keys, put the public key and the feed url in
# Carrel/Info.plist, and run generate_appcast over build/release after each release.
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
hdiutil create -quiet -volname Carrel -srcfolder "$out/dmg" -format UDZO "$dmg"
rm -rf "$out/dmg"

if [ $signed = yes ]; then
    xcrun notarytool submit "$dmg" --keychain-profile carrel --wait
    xcrun stapler staple "$dmg"
    spctl --assess --type open --context context:primary-signature -v "$dmg"
else
    echo "warning: no Developer ID certificate, so this build is not notarized."
    echo "another mac will block it until allowed in System Settings, Privacy & Security."
fi

(cd "$out" && shasum -a 256 "$(basename "$dmg")" | tee "$(basename "$dmg").sha256")
