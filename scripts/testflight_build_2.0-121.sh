#!/bin/zsh
# Farvater One iOS 2.0 (121), beta only: with the open internet and live open paths the paid doors stay out on cellular; whole words at the largest type on iPhone SE.
# ORDEN_CODE is in project.yml for every build. Build 117 stays the one in the App Store draft.
# Archive, export; upload only with UPLOAD=1. Submits nothing to review.
SRC_IOS="${SRC_IOS:-$HOME/Developer/farvater-credit/farvater-ios}"
SRC_ENGINE="${SRC_ENGINE:-$HOME/Developer/farvater-credit/farvater-engine}"
BUILD=121
VERSION=2.0
log() { print -r -- "$(date +%H:%M:%S) $*"; }
ASC_ISSUER_ID=${ASC_ISSUER_ID:?set ASC_ISSUER_ID}
KEY=(-authenticationKeyPath ~/.appstoreconnect/private_keys/AuthKey_LUKM9ZFYP5.p8 -authenticationKeyID LUKM9ZFYP5 -authenticationKeyIssuerID $ASC_ISSUER_ID)
W=${W:?set W to an empty build dir}; [ -e $W ] && { log "FAIL $W уже есть"; exit 1; }
# What goes to the store is what is in git: nothing uncommitted, and both commits named in the log.
for r in "$SRC_IOS" "$SRC_ENGINE"; do
  [ -z "$(git -C "$r" status --porcelain)" ] || { log "FAIL незакоммиченное в ${r:t}"; git -C "$r" status --short | head; exit 1; }
  log "${r:t} $(git -C "$r" rev-parse --short HEAD)"
done
mkdir -p $W
rsync -a --exclude .git --exclude .build --exclude Farvater.xcodeproj --exclude local --exclude Frameworks "$SRC_IOS/" $W/farvater-ios/
rsync -a --exclude .git --exclude .build "$SRC_ENGINE/" $W/farvater-engine/
cd $W/farvater-ios || exit 1
sed -i '' -e "s/CURRENT_PROJECT_VERSION: \"[0-9]*\"/CURRENT_PROJECT_VERSION: \"$BUILD\"/" -e "s/MARKETING_VERSION: \"[0-9.]*\"/MARKETING_VERSION: \"$VERSION\"/" project.yml
grep -q "CURRENT_PROJECT_VERSION: \"$BUILD\"" project.yml && grep -q "MARKETING_VERSION: \"$VERSION\"" project.yml || { log "FAIL версия"; exit 1; }
xcodegen generate > $W/xcodegen.log 2>&1 || { log "FAIL xcodegen"; exit 1; }
log "A: $VERSION ($BUILD)"
nice -n 10 xcodebuild archive -jobs 4 -project Farvater.xcodeproj -scheme Farvater -configuration Release -destination generic/platform=iOS \
  -archivePath $W/Farvater.xcarchive -derivedDataPath $W/dd -allowProvisioningUpdates $KEY > $W/archive.log 2>&1 \
  || { log "FAIL archive"; grep -m5 "error:" $W/archive.log; exit 1; }
APPB=$W/Farvater.xcarchive/Products/Applications/Farvater.app
bins() { strings - $APPB/Farvater; for f in $APPB/PlugIns/*.appex/*(N.x); do strings - "$f"; done }
OR=$(bins | grep -ciE 'joinorden.com/hsub')
GO=$(bins | grep -cE 'runtime\.gopanic|Go buildinf|sing-box|xray')
FW=$(ls $APPB/Frameworks 2>/dev/null | grep -v '^libswift' | wc -l | tr -d ' ')
log "archive ok; Orden-код $OR (>0), следы Go/sing-box/xray $GO (=0), фреймворков в app $FW (=0)"
[ "$OR" -gt 0 ] && [ "$GO" = 0 ] && [ "$FW" = 0 ] || { log "FAIL состав бинаря"; ls $APPB/Frameworks; exit 1; }
{ for f in $APPB/Farvater $APPB/PlugIns/*.appex/*(N.x); do print -r -- "== ${f:t}"; otool -L "$f" | tail -n +2; done } > $W/linked.txt
NONSYS=$(grep -vE "^==|/System/Library/|/usr/lib/" $W/linked.txt | grep -c .)
log "библиотек не из системы: $NONSYS (=0)"; [ "$NONSYS" = 0 ] || { grep -vE "^==|/System/Library/|/usr/lib/" $W/linked.txt; exit 1; }
nice -n 10 xcodebuild -exportArchive -archivePath $W/Farvater.xcarchive -exportPath $W/export -exportOptionsPlist "$SRC_IOS/scripts/ExportOptions-appstore.plist" -allowProvisioningUpdates $KEY > $W/export.log 2>&1 \
  || { log "FAIL export"; grep -m5 "error" $W/export.log; exit 1; }
unzip -p $W/export/Farvater.ipa Payload/Farvater.app/Info.plist > $W/Info.plist
ENC=$(plutil -extract ITSAppUsesNonExemptEncryption raw $W/Info.plist)
VK=$(unzip -p $W/export/Farvater.ipa 'Payload/Farvater.app/Farvater' 'Payload/Farvater.app/PlugIns/*' | strings - | grep -ciE 'vkturn|vk_open')
log "ITSAppUsesNonExemptEncryption $ENC (=false), следы VKTurn $VK (=0)"; [ "$ENC" = false ] && [ "$VK" = 0 ] || { log "FAIL"; exit 1; }
V="$(plutil -extract CFBundleShortVersionString raw $W/Info.plist) ($(plutil -extract CFBundleVersion raw $W/Info.plist))"
log "ipa $(du -h $W/export/Farvater.ipa | cut -f1), версия $V"
[ "$V" = "$VERSION ($BUILD)" ] || { log "FAIL не та версия"; exit 1; }
rm -rf $W/dd
[ "${UPLOAD:-0}" = 1 ] || { log "ARCHIVE DONE, без загрузки (UPLOAD=1 — загрузить)"; exit 0; }
xcrun altool --upload-app -f $W/export/Farvater.ipa -t ios --apiKey LUKM9ZFYP5 --apiIssuer $ASC_ISSUER_ID > $W/upload.log 2>&1
grep -q "UPLOAD SUCCEEDED" $W/upload.log || { log "FAIL upload"; grep -m5 -iE "error|ITMS" $W/upload.log; exit 1; }
log "upload ok $(grep -o 'Delivery UUID: [0-9a-f-]*' $W/upload.log | head -1)"
log "ALL DONE"
