#!/bin/zsh
# Farvater iOS TestFlight 1.0.1 (43) WITH ORDEN_CODE: core 6a49040 (sha d82523a673c9c4e3) — mobile networks. A sweep is called
# off when the network is slow, not the leader (sweep_even): its probes no longer choke a weak cellular link. A dial
# that timed out in the radio's silence is held, not counted against its path (hold_silent): short signal dropouts no
# longer trip the working paths. A flow stopped inside a record on a leader that lost its probe is closed at once, and
# such flows are watched four times a second: the app leaves a frozen path about a second sooner. The exit country
# shows on each path (#exit=).
# Not for App Store. Archive, export; upload only with UPLOAD=1. Submits nothing to beta review.
SRC_IOS="$HOME/Desktop/проекты iOS/Farvater/farvater-ios"
BUILD=43
log() { print -r -- "$(date +%H:%M:%S) $*"; }
KEY=(-authenticationKeyPath ~/.appstoreconnect/private_keys/AuthKey_LUKM9ZFYP5.p8 -authenticationKeyID LUKM9ZFYP5 -authenticationKeyIssuerID $ASC_ISSUER_ID)
W=${W:?set W to an empty build dir}; [ -e $W ] && { log "FAIL $W уже есть"; exit 1; }
mkdir -p $W/ios
rsync -a --exclude .git --exclude .build --exclude Farvater.xcodeproj --exclude local "$SRC_IOS/" $W/ios/
[ "$(shasum -a 256 $W/ios/Frameworks/FarvaterCore.xcframework/ios-arm64/FarvaterCore.framework/FarvaterCore | cut -c1-16)" = d82523a673c9c4e3 ] || { log "FAIL ядро не то (нужно d82523a673c9c4e3)"; exit 1; }
cd $W/ios || exit 1
sed -i '' -e "s/CURRENT_PROJECT_VERSION: \"[0-9]*\"/CURRENT_PROJECT_VERSION: \"$BUILD\"/" project.yml
sed -i '' -e 's/MARKETING_VERSION: "1.0"/MARKETING_VERSION: "1.0.1"/' project.yml
grep -q "CURRENT_PROJECT_VERSION: \"$BUILD\"" project.yml && grep -q 'MARKETING_VERSION: "1.0.1"' project.yml || { log "FAIL версия"; exit 1; }
xcodegen generate > $W/xcodegen.log 2>&1 || { log "FAIL xcodegen"; exit 1; }
log "A: 1.0.1 ($BUILD) с ORDEN_CODE"
nice -n 10 xcodebuild archive -project Farvater.xcodeproj -scheme Farvater -configuration Release -destination generic/platform=iOS \
  -archivePath $W/Farvater.xcarchive -derivedDataPath $W/dd -allowProvisioningUpdates $KEY \
  SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) ORDEN_CODE' > $W/archive.log 2>&1 \
  || { log "FAIL archive"; grep -m5 "error:" $W/archive.log; exit 1; }
APPB=$W/Farvater.xcarchive/Products/Applications/Farvater.app
OR=$( (strings - $APPB/Farvater; for f in $APPB/PlugIns/*.appex/*(N.x); do strings - "$f"; done) | grep -ciE 'ORDEN-')
log "archive ok; ORDEN в бинарях $OR (нужно >0)"
[ "$OR" -gt 0 ] || { log "FAIL нет ORDEN_CODE"; exit 1; }
nice -n 10 xcodebuild -exportArchive -archivePath $W/Farvater.xcarchive -exportPath $W/export -exportOptionsPlist "$SRC_IOS/scripts/ExportOptions-appstore.plist" -allowProvisioningUpdates $KEY > $W/export.log 2>&1 \
  || { log "FAIL export"; grep -m5 "error" $W/export.log; exit 1; }
unzip -p $W/export/Farvater.ipa Payload/Farvater.app/Info.plist > $W/Info.plist
V="$(plutil -extract CFBundleShortVersionString raw $W/Info.plist) ($(plutil -extract CFBundleVersion raw $W/Info.plist))"
log "ipa $(du -h $W/export/Farvater.ipa | cut -f1), версия $V"
[ "$V" = "1.0.1 ($BUILD)" ] || { log "FAIL не та версия"; exit 1; }
rm -rf $W/dd
[ "${UPLOAD:-0}" = 1 ] || { log "ARCHIVE DONE, без загрузки (UPLOAD=1 — загрузить)"; exit 0; }
xcrun altool --upload-app -f $W/export/Farvater.ipa -t ios --apiKey LUKM9ZFYP5 --apiIssuer $ASC_ISSUER_ID > $W/upload.log 2>&1
grep -q "UPLOAD SUCCEEDED" $W/upload.log || { log "FAIL upload"; grep -m5 -iE "error|ITMS" $W/upload.log; exit 1; }
log "upload ok $(grep -o 'Delivery UUID: [0-9a-f-]*' $W/upload.log | head -1)"
log "ALL DONE"
