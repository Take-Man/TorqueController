#!/bin/sh
# TorqueController.app を Universal(arm64 と x86_64)でビルドし、Developer ID で署名する。出力: .build/app/TorqueController.app
# 開発用も配布用も同じ証明書で、Hardened Runtime とタイムスタンプ付きで署名する。
# 証明書が変わると指定要件が変わり、アクセシビリティの許可が外れるため、ほかの署名には落とさない。
# 証明書: TORQUE_SIGN_IDENTITY があればそれを使い、なければキーチェーンの Developer ID Application がちょうど1つのときにそれを使う。
set -eu
cd "$(dirname "$0")/.."
BUNDLE_ID="com.takeman.torquecontroller"
APP=".build/app/TorqueController.app"
DICTIONARY=".build/dictionary/torque.dict"
ARCHS="--arch arm64 --arch x86_64"

if [ ! -f "$DICTIONARY" ]; then
  echo "辞書がありません。scripts/fetch-dictionary.sh と scripts/build-dictionary.sh を実行してください。" >&2
  exit 1
fi

if [ -n "${TORQUE_SIGN_IDENTITY:-}" ]; then
  IDENTITY="$TORQUE_SIGN_IDENTITY"
else
  FOUND="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"$/\1/p')"
  if [ "$(printf '%s' "$FOUND" | grep -c .)" -ne 1 ]; then
    echo "キーチェーンに Developer ID Application の証明書がちょうど1つありません。TORQUE_SIGN_IDENTITY で指定してください。" >&2
    printf '%s\n' "$FOUND" >&2
    exit 1
  fi
  IDENTITY="$FOUND"
fi

swift build -c release $ARCHS --product TorqueController
BIN="$(swift build -c release $ARCHS --show-bin-path)/TorqueController"
lipo "$BIN" -verify_arch arm64 x86_64
scripts/build-icons.sh >/dev/null

pkill -x TorqueController || true
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp App/Info.plist "$APP/Contents/Info.plist"
cp "$DICTIONARY" "$APP/Contents/Resources/torque.dict"
cp ThirdParty/Mozc-LICENSE.txt "$APP/Contents/Resources/Mozc-LICENSE.txt"
cp .build/icon/AppIcon.icns .build/icon/MenuBarIcon.png .build/icon/MenuBarIcon@2x.png "$APP/Contents/Resources/"
cp "$BIN" "$APP/Contents/MacOS/TorqueController"

# entitlement は付けない。アクセシビリティ、CGEventTap、辞書の読み取り専用のメモリマップは Hardened Runtime のままで動く
codesign --force --sign "$IDENTITY" --identifier "$BUNDLE_ID" --options runtime --timestamp "$APP"
codesign --verify --strict --verbose=2 "$APP"
echo "$APP"
