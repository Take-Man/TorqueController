#!/bin/sh
# 配布用の .dmg を作り、公証に出して、.app と .dmg にチケットを貼る。出力: .build/TorqueController-<版>.dmg
# .dmg の中の .app にもチケットが付くよう、先に .app を公証に出してチケットを貼ってから .dmg を作り、.dmg も公証に出す。
# 公証の認証情報は、キーチェーンのプロファイル torque-notary(xcrun notarytool store-credentials で登録)を使う。
set -eu
cd "$(dirname "$0")/.."
NOTARY_PROFILE="torque-notary"
APP=".build/app/TorqueController.app"
STAGE=".build/dmg"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' App/Info.plist)"
DMG=".build/TorqueController-$VERSION.dmg"
GUIDE="はじめにお読みください.rtf"
NOTARY_OUT=".build/notary"

if ! xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then
  echo "公証のプロファイル $NOTARY_PROFILE を使えません。xcrun notarytool store-credentials $NOTARY_PROFILE で登録してください。" >&2
  exit 1
fi

scripts/build-app.sh

# 公証には Developer ID、Hardened Runtime、タイムスタンプの3つが要る
INFO="$(codesign -dvv "$APP" 2>&1)"
IDENTITY="$(printf '%s\n' "$INFO" | sed -n 's/^Authority=\(Developer ID Application: .*\)$/\1/p')"
if [ -z "$IDENTITY" ] || ! printf '%s\n' "$INFO" | grep -q '(runtime)' || ! printf '%s\n' "$INFO" | grep -q '^Timestamp='; then
  echo "Developer ID、Hardened Runtime、タイムスタンプで署名されていないので、.dmg を作りません。" >&2
  exit 1
fi

# 使い方: notarize ファイル 名前。通るまで待ち、通らなければログを取得して止まる
mkdir -p "$NOTARY_OUT"
notarize() {
  xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json > "$NOTARY_OUT/$2-submit.json" || true
  STATUS="$(plutil -extract status raw -o - "$NOTARY_OUT/$2-submit.json" 2>/dev/null || echo unknown)"
  ID="$(plutil -extract id raw -o - "$NOTARY_OUT/$2-submit.json" 2>/dev/null || true)"
  echo "公証($2): $STATUS ($ID)"
  if [ -n "$ID" ]; then
    xcrun notarytool log "$ID" --keychain-profile "$NOTARY_PROFILE" "$NOTARY_OUT/$2-log.json" >/dev/null || true
  fi
  if [ "$STATUS" != "Accepted" ]; then
    echo "公証に通りませんでした。ログ: $NOTARY_OUT/$2-log.json" >&2
    cat "$NOTARY_OUT/$2-submit.json" >&2
    [ -f "$NOTARY_OUT/$2-log.json" ] && cat "$NOTARY_OUT/$2-log.json" >&2
    exit 1
  fi
}

# 1. .app
ditto -c -k --keepParent "$APP" "$NOTARY_OUT/TorqueController.zip"
notarize "$NOTARY_OUT/TorqueController.zip" app
xcrun stapler staple "$APP"

# 2. .dmg
rm -rf "$STAGE"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/TorqueController.app"
ln -s /Applications "$STAGE/Applications"
textutil -convert rtf -inputencoding UTF-8 -output "$STAGE/$GUIDE" App/ReadMe-ja.html

hdiutil create -volname "TorqueController $VERSION" -srcfolder "$STAGE" -format ULMO -ov "$DMG" >/dev/null
rm -rf "$STAGE"
codesign --force --sign "$IDENTITY" --timestamp "$DMG"
hdiutil verify "$DMG" >/dev/null
notarize "$DMG" dmg
xcrun stapler staple "$DMG"

# 確認: チケット、Gatekeeper の判定、.dmg の中の .app のチケット
xcrun stapler validate "$APP"
xcrun stapler validate "$DMG"
spctl -a -t exec -vv "$APP"
spctl -a -t open --context context:primary-signature -vv "$DMG"
MOUNT="$(hdiutil attach -nobrowse -readonly "$DMG" | awk -F'\t' '/\/Volumes\//{print $NF}')"
xcrun stapler validate "$MOUNT/TorqueController.app"
hdiutil detach -quiet "$MOUNT"
du -h "$DMG"
