#!/bin/bash
# 배포용 Talkeys-<버전>.dmg를 만들고 Apple 공증을 받는다. 자동 업데이트용 dist/appcast.xml도 만든다.
# --publish를 붙이면 GitHub 릴리스 v<버전>을 만들고 DMG와 appcast.xml을 올린다.
# 앱은 https://github.com/cloud9209/talkeys/releases/latest/download/appcast.xml 을 하루에 한 번 확인한다.
# Sparkle 서명 키는 로그인 키체인의 talkeys 계정에 있다(generate_keys --account talkeys). 공개 키는 Info.plist의 SUPublicEDKey.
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

# 자동 업데이트 목록. 최신 버전 하나만 적는다.
BUILD=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" Resources/Info.plist)
MIN_OS=$(/usr/libexec/PlistBuddy -c "Print LSMinimumSystemVersion" Resources/Info.plist)
SIGNATURE=$(.build/artifacts/sparkle/Sparkle/bin/sign_update --account talkeys "$DMG")
URL="https://github.com/cloud9209/talkeys/releases/download/v$VERSION/Talkeys-$VERSION.dmg"
cat > dist/appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Talkeys</title>
    <item>
      <title>Talkeys $VERSION</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$MIN_OS</sparkle:minimumSystemVersion>
      <link>https://github.com/cloud9209/talkeys/releases/tag/v$VERSION</link>
      <enclosure url="$URL" type="application/octet-stream" $SIGNATURE />
    </item>
  </channel>
</rss>
XML
echo "ready $DMG, dist/appcast.xml"

if [ "${1:-}" = "--publish" ]; then
    NOTES="${RELEASE_NOTES:-Talkeys $VERSION}"
    git push -q origin HEAD
    # README의 맥 다운로드 버튼은 releases/latest/download/Talkeys.dmg를 가리킨다. 버전 없는 이름으로도 같이 올린다.
    cp "$DMG" dist/Talkeys.dmg
    gh release create "v$VERSION" "$DMG" dist/Talkeys.dmg dist/appcast.xml --target "$(git rev-parse HEAD)" --title "Talkeys $VERSION" --notes "$NOTES"
fi
