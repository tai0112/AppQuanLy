#!/usr/bin/env bash
# Kiểm tra IPA đã export (macOS / Codemagic) TRƯỚC khi gửi TestFlight: có widget extension, đúng bundle id,
# phiên bản khớp, chữ ký hợp lệ, App Group có trong entitlements và provisioning profile của cả app lẫn extension.
# Không in toàn bộ profile / chứng chỉ ra log. Thoát mã ≠ 0 nếu có bất kỳ sai lệch nào.
# Dùng: app/ios/scripts/verify_ipa.sh [đường dẫn .ipa]   (mặc định: build/ios/ipa/*.ipa, chạy trong thư mục app/)
set -euo pipefail

APP_ID="vn.lht.lintin"
EXT_ID="vn.lht.lintin.LHTWidget"
GROUP="group.vn.lht.money"
EXT_POINT="com.apple.widgetkit-extension"

IPA="${1:-$(find build/ios/ipa -name '*.ipa' -print -quit 2>/dev/null || true)}"
[[ -n "$IPA" && -f "$IPA" ]] || { echo "❌ Không tìm thấy IPA"; exit 1; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
unzip -q "$IPA" -d "$TMP"
APP=$(find "$TMP/Payload" -maxdepth 1 -name '*.app' -print -quit)
EXT="$APP/PlugIns/LHTWidget.appex"
FAIL=0
fail() { echo "❌ $*"; FAIL=1; }
ok() { echo "✅ $*"; }
plist() { /usr/libexec/PlistBuddy -c "Print :$2" "$1" 2>/dev/null || true; }

[[ -d "$APP" ]] || { echo "❌ IPA không có .app trong Payload"; exit 1; }
[[ -d "$EXT" ]] || { echo "❌ IPA thiếu PlugIns/LHTWidget.appex (widget chưa được nhúng)"; exit 1; }
ok "Có PlugIns/LHTWidget.appex"

# Bundle id
[[ "$(plist "$APP/Info.plist" CFBundleIdentifier)" == "$APP_ID" ]] && ok "Bundle id app = $APP_ID" || fail "Bundle id app sai: $(plist "$APP/Info.plist" CFBundleIdentifier)"
[[ "$(plist "$EXT/Info.plist" CFBundleIdentifier)" == "$EXT_ID" ]] && ok "Bundle id extension = $EXT_ID" || fail "Bundle id extension sai: $(plist "$EXT/Info.plist" CFBundleIdentifier)"

# Executable + extension point
EXE=$(plist "$EXT/Info.plist" CFBundleExecutable)
[[ -n "$EXE" && -f "$EXT/$EXE" ]] && ok "Executable extension tồn tại ($EXE)" || fail "Thiếu executable extension ($EXE)"
[[ "$(plist "$EXT/Info.plist" NSExtension:NSExtensionPointIdentifier)" == "$EXT_POINT" ]] && ok "Extension point = $EXT_POINT" || fail "Sai NSExtensionPointIdentifier"

# Phiên bản khớp (kể cả khi build với --build-name / --build-number)
for key in CFBundleShortVersionString CFBundleVersion; do
  a=$(plist "$APP/Info.plist" $key); e=$(plist "$EXT/Info.plist" $key)
  [[ -n "$a" && "$a" == "$e" ]] && ok "$key khớp ($a)" || fail "$key lệch: app=$a extension=$e"
done
if [[ -n "${EXPECTED_BUILD_NAME:-}" ]]; then
  [[ "$(plist "$APP/Info.plist" CFBundleShortVersionString)" == "$EXPECTED_BUILD_NAME" ]] || fail "Version app khác EXPECTED_BUILD_NAME=$EXPECTED_BUILD_NAME"
fi
if [[ -n "${EXPECTED_BUILD_NUMBER:-}" ]]; then
  [[ "$(plist "$APP/Info.plist" CFBundleVersion)" == "$EXPECTED_BUILD_NUMBER" ]] || fail "Build app khác EXPECTED_BUILD_NUMBER=$EXPECTED_BUILD_NUMBER"
fi

# Chữ ký
codesign --verify --strict --verbose=1 "$EXT" >/dev/null 2>&1 && ok "Chữ ký extension hợp lệ" || fail "Chữ ký extension không hợp lệ"
codesign --verify --strict --verbose=1 "$APP" >/dev/null 2>&1 && ok "Chữ ký app hợp lệ" || fail "Chữ ký app không hợp lệ"

# Entitlements trong chữ ký + profile nhúng (chỉ trích các khoá cần thiết)
check_bundle() {
  local bundle="$1" want_id="$2" label="$3"
  local ent="$TMP/$label.ent.plist" prof="$TMP/$label.prof.plist"
  codesign -d --entitlements - --xml "$bundle" >"$ent" 2>/dev/null || true
  if /usr/libexec/PlistBuddy -c "Print :com.apple.security.application-groups" "$ent" 2>/dev/null | grep -qx "[[:space:]]*$GROUP"; then
    ok "$label: chữ ký có App Group $GROUP"
  else
    fail "$label: chữ ký thiếu App Group $GROUP"
  fi
  local appid team
  appid=$(plist "$ent" application-identifier)
  team=$(plist "$ent" com.apple.developer.team-identifier)
  [[ "$appid" == *".${want_id}" ]] && ok "$label: application-identifier khớp $want_id" || fail "$label: application-identifier sai ($appid)"
  echo "$team" >"$TMP/$label.team"
  if [[ -f "$bundle/embedded.mobileprovision" ]]; then
    security cms -D -i "$bundle/embedded.mobileprovision" >"$prof" 2>/dev/null || true
    if /usr/libexec/PlistBuddy -c "Print :Entitlements:com.apple.security.application-groups" "$prof" 2>/dev/null | grep -qx "[[:space:]]*$GROUP"; then
      ok "$label: provisioning profile cho phép App Group"
    else
      fail "$label: provisioning profile KHÔNG có App Group $GROUP (bật App Groups cho App ID rồi tạo lại profile)"
    fi
    local papp
    papp=$(plist "$prof" Entitlements:application-identifier)
    [[ "$papp" == *".${want_id}" ]] && ok "$label: profile đúng App ID" || fail "$label: profile sai App ID ($papp)"
    local pteam
    pteam=$(plist "$prof" TeamIdentifier:0)
    [[ -n "$team" && "$pteam" == "$team" ]] && ok "$label: profile cùng team chữ ký" || fail "$label: team profile ($pteam) khác team chữ ký ($team)"
  else
    fail "$label: thiếu embedded.mobileprovision"
  fi
}
check_bundle "$APP" "$APP_ID" app
check_bundle "$EXT" "$EXT_ID" extension
[[ "$(cat "$TMP/app.team")" == "$(cat "$TMP/extension.team")" ]] && ok "App và extension cùng team" || fail "App và extension khác team"

if [[ $FAIL -ne 0 ]]; then
  echo "KIỂM TRA IPA: THẤT BẠI — không gửi TestFlight"
  exit 1
fi
echo "KIỂM TRA IPA: ĐẠT"
