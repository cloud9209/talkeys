#!/bin/bash
# 배포용 Talkeys-<버전>.dmg를 만들고 Apple 공증을 받는다. 결과는 dist/에 생긴다.
# 공증 프로필: xcrun notarytool store-credentials 로 만든 키체인 프로필 이름 (기본 comnyang-notary-20260908).
# 샌드박스 안에서는 키체인 프로필을 못 찾으므로 일반 터미널에서 실행한다.
set -euo pipefail
cd "$(dirname "$0")/.."

PROFILE="${NOTARY_PROFILE:-comnyang-notary-20260908}"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
DMG="dist/Talkeys-$VERSION.dmg"

./scripts/build-app.sh --no-install

STAGE=$(mktemp -d)
ditto build/Talkeys.app "$STAGE/Talkeys.app"
ln -s /Applications "$STAGE/Applications"
mkdir -p dist
rm -f "$DMG"
hdiutil create -volname "Talkeys" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE"

IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/ {print $2; exit}')
codesign --force --timestamp --sign "$IDENTITY" "$DMG"
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"
spctl -a -t open --context context:primary-signature -vv "$DMG"
shasum -a 256 "$DMG"
echo "ready $DMG"
