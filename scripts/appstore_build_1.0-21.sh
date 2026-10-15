#!/bin/zsh
# Farvater iOS App Store 1.0 (21) WITHOUT ORDEN_CODE on farvater-ios eecde9d + core a8b8174 (the xcframework already in Frameworks/).
# Same sources as the rejected 1.0 (19) (tests 58/58 on 12.10): archive, Orden=0 check, export, upload, wait VALID. Submits nothing.
S=/path/redacted
SRC_IOS="$HOME/Desktop/проекты iOS/Farvater/farvater-ios"
BUILD=21
log() { print -r -- "$(date +%H:%M:%S) $*"; }
KEY=(-authenticationKeyPath ~/.appstoreconnect/private_keys/AuthKey_LUKM9ZFYP5.p8 -authenticationKeyID LUKM9ZFYP5 -authenticationKeyIssuerID $ASC_ISSUER_ID)
[ "$(git -C "$SRC_IOS" rev-parse --short HEAD)" = eecde9d ] || { log "FAIL ios не на eecde9d"; exit 1; }
W=$S/b21; [ -e $W ] && { log "FAIL $W уже есть"; exit 1; }
mkdir -p $W/ios
rsync -a --exclude .git --exclude .build --exclude Farvater.xcodeproj --exclude local "$SRC_IOS/" $W/ios/
strings $W/ios/Frameworks/FarvaterCore.xcframework/ios-arm64/FarvaterCore.framework/FarvaterCore | grep -q h2Shaper || { log "FAIL ядро не a8b8174"; exit 1; }
cd $W/ios || exit 1
sed -i '' "s/CURRENT_PROJECT_VERSION: \"19\"/CURRENT_PROJECT_VERSION: \"$BUILD\"/" project.yml
grep -q "CURRENT_PROJECT_VERSION: \"$BUILD\"" project.yml && grep -q 'MARKETING_VERSION: "1.0"' project.yml || { log "FAIL версия"; exit 1; }
xcodegen generate > $W/xcodegen.log 2>&1 || { log "FAIL xcodegen"; exit 1; }
log "A: исходники eecde9d, ядро a8b8174, 1.0 ($BUILD)"
nice -n 10 xcodebuild archive -project Farvater.xcodeproj -scheme Farvater -configuration Release -destination generic/platform=iOS \
  -archivePath $W/Farvater.xcarchive -derivedDataPath $W/dd -allowProvisioningUpdates $KEY > $W/archive.log 2>&1 \
  || { log "FAIL archive"; grep -m5 "error:" $W/archive.log; exit 1; }
APPB=$W/Farvater.xcarchive/Products/Applications/Farvater.app
OR=$( (strings - $APPB/Farvater; for f in $APPB/PlugIns/*.appex/*(N.x); do strings - "$f"; done) | grep -ciE 'myorden|joinorden|viporden|ORDEN-')
RS=$(grep -rlai "orden" $APPB --include='*.strings' | wc -l | tr -d ' ')
PM=$(ls $APPB/PrivacyInfo.xcprivacy $APPB/PlugIns/FarvaterTunnel.appex/PrivacyInfo.xcprivacy 2>/dev/null | wc -l | tr -d ' ')
log "archive ok; Orden в бинарях $OR, в строках $RS, манифестов $PM"
[ "$OR" = 0 ] && [ "$RS" = 0 ] && [ "$PM" = 2 ] || { log "FAIL Orden в сборке или нет манифестов"; exit 1; }
nice -n 10 xcodebuild -exportArchive -archivePath $W/Farvater.xcarchive -exportPath $W/export -exportOptionsPlist $S/farvater-ExportOptions.plist -allowProvisioningUpdates $KEY > $W/export.log 2>&1 \
  || { log "FAIL export"; grep -m5 "error" $W/export.log; exit 1; }
unzip -p $W/export/Farvater.ipa Payload/Farvater.app/Info.plist > $W/Info.plist
V="$(plutil -extract CFBundleShortVersionString raw $W/Info.plist) ($(plutil -extract CFBundleVersion raw $W/Info.plist))"
plutil -extract ITSAppUsesNonExemptEncryption raw $W/Info.plist >/dev/null 2>&1 && { log "FAIL ключ шифрования в Info.plist"; exit 1; }
log "ipa $(du -h $W/export/Farvater.ipa | cut -f1), версия $V, ключа шифрования нет"
[ "$V" = "1.0 ($BUILD)" ] || { log "FAIL не та версия"; exit 1; }
rm -rf $W/dd
xcrun altool --upload-app -f $W/export/Farvater.ipa -t ios --apiKey LUKM9ZFYP5 --apiIssuer $ASC_ISSUER_ID > $W/upload.log 2>&1
grep -q "UPLOAD SUCCEEDED" $W/upload.log || { log "FAIL upload"; grep -m5 -iE "error|ITMS" $W/upload.log; exit 1; }
log "upload ok $(grep -o 'Delivery UUID: [0-9a-f-]*' $W/upload.log | head -1)"
log "ALL DONE"
