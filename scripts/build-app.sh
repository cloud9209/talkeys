#!/bin/bash
# Talkeys.app을 build/ 아래에 만든다. 권한(마이크, 손쉬운 사용)이 앱 단위로 붙도록 앱 번들로 묶는다.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release

APP="build/Talkeys.app"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/Talkeys "$APP/Contents/MacOS/Talkeys"
# 자동 업데이트(Sparkle) 프레임워크는 Contents/Frameworks에 두고 실행 파일이 그곳을 찾게 한다.
rm -rf "$APP/Contents/Frameworks"
mkdir -p "$APP/Contents/Frameworks"
ditto .build/release/Sparkle.framework "$APP/Contents/Frameworks/Sparkle.framework"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/Talkeys" 2>/dev/null || true
# MLX가 실행 파일 옆에서 GPU 셰이더 묶음을 찾는다. Metal 도구가 없으면 xcodebuild -downloadComponent MetalToolchain
BUILD_DIR="$PWD/.build" bash .build/checkouts/speech-swift/scripts/build_mlx_metallib.sh release >/dev/null
cp .build/release/mlx.metallib "$APP/Contents/MacOS/mlx.metallib"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# 지운 효과음이 앱 안에 남지 않도록 Resources를 비우고 다시 채운다.
rm -rf "$APP/Contents/Resources"
mkdir -p "$APP/Contents/Resources"
cp Resources/Sounds/*.wav "$APP/Contents/Resources/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
# 화면 문구 번역. 한국어 문구가 키이고 en.lproj에 영어가 있다.
cp -R Resources/en.lproj Resources/ko.lproj "$APP/Contents/Resources/"
# 배포용 Developer ID가 있으면 그걸로 서명하고(공증에 필요한 hardened runtime 포함), 없으면 Apple Development,
# 그것도 없으면 임시 서명한다. 임시 서명은 빌드할 때마다 손쉬운 사용 권한이 풀린다.
IDENTITIES=$(security find-identity -v -p codesigning)
IDENTITY=$(echo "$IDENTITIES" | awk -F'"' '/Developer ID Application/ {print $2; exit}')
[ -z "$IDENTITY" ] && IDENTITY=$(echo "$IDENTITIES" | awk -F'"' '/Apple Development/ {print $2; exit}')
if [ -n "$IDENTITY" ]; then
    # Sparkle 안쪽 도우미부터 바깥쪽 순서로 서명한다 (공증은 안쪽 코드까지 모두 Developer ID 서명을 요구한다).
    SPARKLE="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
    for helper in "$SPARKLE"/XPCServices/*.xpc "$SPARKLE/Autoupdate" "$SPARKLE/Updater.app"; do
        [ -e "$helper" ] && codesign --force --options runtime --timestamp --sign "$IDENTITY" "$helper"
    done
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP/Contents/Frameworks/Sparkle.framework"
    codesign --force --options runtime --timestamp --entitlements Resources/Talkeys.entitlements \
        --sign "$IDENTITY" "$APP/Contents/MacOS/mlx.metallib" "$APP"
    echo "signed with ${IDENTITY%% (*}"
else
    codesign --force --sign - "$APP"
    echo "signed ad-hoc"
fi

echo "built $APP"

# Raycast와 Spotlight가 앱으로 찾도록 응용 프로그램 폴더에 설치한다. 배포 파일만 만들 때는 --no-install.
[ "${1:-}" = "--no-install" ] && exit 0
INSTALLED="/Applications/Talkeys.app"
rm -rf "$INSTALLED"
ditto "$APP" "$INSTALLED"
echo "installed $INSTALLED"
