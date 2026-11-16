#!/bin/zsh
# Farvater iOS App Store 1.0.1 (62) WITHOUT ORDEN_CODE: app 54a98bd, core farvater-core 2069e3e (tag ios-1.0.1-62), sha 4c3f5c6638412058.
# Archive, Orden=0 check, export, upload. Submits nothing.
SRC_IOS="${SRC_IOS:-$HOME/Desktop/проекты iOS/Farvater/farvater-ios}"
BUILD=62
log() { print -r -- "$(date +%H:%M:%S) $*"; }
KEY=(-authenticationKeyPath ~/.appstoreconnect/private_keys/AuthKey_LUKM9ZFYP5.p8 -authenticationKeyID LUKM9ZFYP5 -authenticationKeyIssuerID $ASC_ISSUER_ID)
W=${W:?set W to an empty build dir}; [ -e $W ] && { log "FAIL $W уже есть"; exit 1; }
mkdir -p $W/ios
rsync -a --exclude .git --exclude .build --exclude Farvater.xcodeproj --exclude local "$SRC_IOS/" $W/ios/
[ "$(shasum -a 256 $W/ios/Frameworks/FarvaterCore.xcframework/ios-arm64/FarvaterCore.framework/FarvaterCore | cut -c1-16)" = 4c3f5c6638412058 ] || { log "FAIL ядро не то"; exit 1; }
cd $W/ios || exit 1
sed -i '' -e "s/CURRENT_PROJECT_VERSION: \"[0-9]*\"/CURRENT_PROJECT_VERSION: \"$BUILD\"/" -e 's/MARKETING_VERSION: "1.0"/MARKETING_VERSION: "1.0.1"/' project.yml
grep -q "CURRENT_PROJECT_VERSION: \"$BUILD\"" project.yml && grep -q 'MARKETING_VERSION: "1.0.1"' project.yml || { log "FAIL версия"; exit 1; }
xcodegen generate > $W/xcodegen.log 2>&1 || { log "FAIL xcodegen"; exit 1; }
log "A: App Store 1.0.1 ($BUILD) без ORDEN_CODE"
nice -n 10 xcodebuild archive -project Farvater.xcodeproj -scheme Farvater -configuration Release -destination generic/platform=iOS \
  -archivePath $W/Farvater.xcarchive -derivedDataPath $W/dd -allowProvisioningUpdates $KEY > $W/archive.log 2>&1 \
  || { log "FAIL archive"; grep -m5 "error:" $W/archive.log; exit 1; }
APPB=$W/Farvater.xcarchive/Products/Applications/Farvater.app
OR=$( (strings - $APPB/Farvater; for f in $APPB/PlugIns/*.appex/*(N.x); do strings - "$f"; done) | grep -ciE 'myorden|joinorden|viporden|ORDEN-')
RS=$(grep -rlai "orden" $APPB --include='*.strings' | wc -l | tr -d ' ')
PM=$(ls $APPB/PrivacyInfo.xcprivacy $APPB/PlugIns/FarvaterTunnel.appex/PrivacyInfo.xcprivacy 2>/dev/null | wc -l | tr -d ' ')
log "archive ok; Orden в бинарях $OR, в строках $RS, манифестов $PM"
[ "$OR" = 0 ] && [ "$RS" = 0 ] && [ "$PM" = 2 ] || { log "FAIL Orden в сборке или нет манифестов"; exit 1; }
nice -n 10 xcodebuild -exportArchive -archivePath $W/Farvater.xcarchive -exportPath $W/export -exportOptionsPlist "$SRC_IOS/scripts/ExportOptions-appstore.plist" -allowProvisioningUpdates $KEY > $W/export.log 2>&1 \
  || { log "FAIL export"; grep -m5 "error" $W/export.log; exit 1; }
unzip -p $W/export/Farvater.ipa Payload/Farvater.app/Info.plist > $W/Info.plist
V="$(plutil -extract CFBundleShortVersionString raw $W/Info.plist) ($(plutil -extract CFBundleVersion raw $W/Info.plist))"
log "ipa $(du -h $W/export/Farvater.ipa | cut -f1), версия $V"
[ "$V" = "1.0.1 ($BUILD)" ] || { log "FAIL не та версия"; exit 1; }
rm -rf $W/dd
xcrun altool --upload-app -f $W/export/Farvater.ipa -t ios --apiKey LUKM9ZFYP5 --apiIssuer $ASC_ISSUER_ID > $W/upload.log 2>&1
grep -q "UPLOAD SUCCEEDED" $W/upload.log || { log "FAIL upload"; grep -m5 -iE "error|ITMS" $W/upload.log; exit 1; }
log "upload ok $(grep -o 'Delivery UUID: [0-9a-f-]*' $W/upload.log | head -1)"
log "ALL DONE"
