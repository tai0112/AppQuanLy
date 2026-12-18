#!/usr/bin/env bash
# Cổng kiểm tra IPA đã export trước khi tải lên TestFlight.
# Giải nén IPA vào thư mục tạm, đọc chữ ký và entitlements thực tế bằng codesign/plutil/security.
set -euo pipefail

TEAM_ID="LW3CBN8949"
APP_GROUP="group.vn.lht.money"
RUNNER_BUNDLE="vn.lht.lintin"
WIDGET_BUNDLE="vn.lht.lintin.LHTWidget"
FIREBASE_PROJECT="lintin-593e3"

IPA_PATH="${1:-}"
if [ -z "$IPA_PATH" ]; then
  shopt -s nullglob
  ipas=(build/ios/ipa/*.ipa)
  if [ "${#ipas[@]}" -ne 1 ]; then
    echo "ERROR: Cần đúng 1 file IPA trong build/ios/ipa/, tìm thấy ${#ipas[@]}." >&2
    exit 1
  fi
  IPA_PATH="${ipas[0]}"
fi

[ -f "$IPA_PATH" ] || { echo "ERROR: Không thấy IPA: $IPA_PATH" >&2; exit 1; }

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

unzip -q "$IPA_PATH" -d "$TMP_DIR"

shopt -s nullglob
apps=("$TMP_DIR/Payload"/*.app)
if [ "${#apps[@]}" -ne 1 ] || [ "$(basename "${apps[0]}")" != "Runner.app" ]; then
  echo "ERROR: Payload phải chứa duy nhất Runner.app (hiện có ${#apps[@]})." >&2
  exit 1
fi
APP_DIR="${apps[0]}"

appex_list=("$APP_DIR/PlugIns"/*.appex)
if [ "${#appex_list[@]}" -ne 1 ] || [ "$(basename "${appex_list[0]}")" != "LHTWidget.appex" ]; then
  echo "ERROR: PlugIns phải chứa duy nhất LHTWidget.appex (hiện có ${#appex_list[@]})." >&2
  exit 1
fi
WIDGET_DIR="${appex_list[0]}"

echo "Kiểm tra ảnh nền trong LHTWidget.appex..."
for theme in midnight morning minimal sakura nightCat; do
  image="$WIDGET_DIR/$theme.jpg"
  if [ ! -s "$image" ] || ! sips -g format "$image" 2>/dev/null | grep -qi 'format: jpeg'; then
    echo "ERROR: Thiếu hoặc không đọc được LHTWidget.appex/$theme.jpg" >&2
    exit 1
  fi
  echo "   OK: $theme.jpg"
done

echo "1. Xác minh chữ ký codesign..."
codesign --verify --deep --strict --verbose=2 "$APP_DIR"
codesign --verify --strict --verbose=2 "$WIDGET_DIR"

echo "2. Kiểm tra Info.plist và đồng bộ phiên bản..."
r_id=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP_DIR/Info.plist")
r_ver=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP_DIR/Info.plist")
r_bld=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP_DIR/Info.plist")

w_id=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$WIDGET_DIR/Info.plist")
w_ver=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$WIDGET_DIR/Info.plist")
w_bld=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$WIDGET_DIR/Info.plist")
w_ext=$(/usr/libexec/PlistBuddy -c "Print :NSExtension:NSExtensionPointIdentifier" "$WIDGET_DIR/Info.plist")

[ "$r_id" = "$RUNNER_BUNDLE" ] || { echo "ERROR: Runner CFBundleIdentifier=$r_id != $RUNNER_BUNDLE" >&2; exit 1; }
[ "$w_id" = "$WIDGET_BUNDLE" ] || { echo "ERROR: Widget CFBundleIdentifier=$w_id != $WIDGET_BUNDLE" >&2; exit 1; }
[ "$w_ext" = "com.apple.widgetkit-extension" ] || { echo "ERROR: NSExtensionPointIdentifier=$w_ext != com.apple.widgetkit-extension" >&2; exit 1; }
if [ "$r_ver" != "$w_ver" ] || [ "$r_bld" != "$w_bld" ]; then
  echo "ERROR: Phiên bản không khớp: Runner=$r_ver ($r_bld), LHTWidget=$w_ver ($w_bld)" >&2
  exit 1
fi
echo "   OK: Version=$r_ver ($r_bld), BundleIDs=$r_id & $w_id"

echo "3. Kiểm tra entitlements đã ký thực tế..."
R_ENT="$TMP_DIR/runner.entitlements.plist"
W_ENT="$TMP_DIR/widget.entitlements.plist"
codesign -d --entitlements :- "$APP_DIR" > "$R_ENT" 2>/dev/null
codesign -d --entitlements :- "$WIDGET_DIR" > "$W_ENT" 2>/dev/null

r_team=$(/usr/libexec/PlistBuddy -c "Print :com.apple.developer.team-identifier" "$R_ENT" 2>/dev/null || true)
r_app_id=$(/usr/libexec/PlistBuddy -c "Print :application-identifier" "$R_ENT" 2>/dev/null || true)
r_aps=$(/usr/libexec/PlistBuddy -c "Print :aps-environment" "$R_ENT" 2>/dev/null || true)
r_grp=$(/usr/libexec/PlistBuddy -c "Print :com.apple.security.application-groups" "$R_ENT" 2>/dev/null || true)

w_team=$(/usr/libexec/PlistBuddy -c "Print :com.apple.developer.team-identifier" "$W_ENT" 2>/dev/null || true)
w_app_id=$(/usr/libexec/PlistBuddy -c "Print :application-identifier" "$W_ENT" 2>/dev/null || true)
w_grp=$(/usr/libexec/PlistBuddy -c "Print :com.apple.security.application-groups" "$W_ENT" 2>/dev/null || true)

[ "$r_team" = "$TEAM_ID" ] || { echo "ERROR: Runner team=$r_team != $TEAM_ID" >&2; exit 1; }
[ "$w_team" = "$TEAM_ID" ] || { echo "ERROR: Widget team=$w_team != $TEAM_ID" >&2; exit 1; }
[ "$r_app_id" = "${TEAM_ID}.${RUNNER_BUNDLE}" ] || { echo "ERROR: Runner application-identifier=$r_app_id" >&2; exit 1; }
[ "$w_app_id" = "${TEAM_ID}.${WIDGET_BUNDLE}" ] || { echo "ERROR: Widget application-identifier=$w_app_id" >&2; exit 1; }
[ "$r_aps" = "production" ] || { echo "ERROR: Runner aps-environment='$r_aps' (cần 'production')" >&2; exit 1; }
[[ "$r_grp" == *"$APP_GROUP"* ]] || { echo "ERROR: Runner thiếu App Group $APP_GROUP" >&2; exit 1; }
[[ "$w_grp" == *"$APP_GROUP"* ]] || { echo "ERROR: LHTWidget thiếu App Group $APP_GROUP" >&2; exit 1; }

echo "4. Kiểm tra embedded.mobileprovision & GoogleService-Info.plist..."
[ -f "$APP_DIR/embedded.mobileprovision" ] || { echo "ERROR: Runner thiếu embedded.mobileprovision" >&2; exit 1; }
[ -f "$WIDGET_DIR/embedded.mobileprovision" ] || { echo "ERROR: LHTWidget thiếu embedded.mobileprovision" >&2; exit 1; }

GS_PLIST="$APP_DIR/GoogleService-Info.plist"
[ -f "$GS_PLIST" ] || { echo "ERROR: Runner.app thiếu GoogleService-Info.plist" >&2; exit 1; }
gs_bid=$(/usr/libexec/PlistBuddy -c "Print :BUNDLE_ID" "$GS_PLIST" 2>/dev/null || true)
gs_pid=$(/usr/libexec/PlistBuddy -c "Print :PROJECT_ID" "$GS_PLIST" 2>/dev/null || true)
[ "$gs_bid" = "$RUNNER_BUNDLE" ] || { echo "ERROR: GoogleService-Info.plist BUNDLE_ID=$gs_bid != $RUNNER_BUNDLE" >&2; exit 1; }
[ "$gs_pid" = "$FIREBASE_PROJECT" ] || { echo "ERROR: GoogleService-Info.plist PROJECT_ID=$gs_pid != $FIREBASE_PROJECT" >&2; exit 1; }

echo "PASS: IPA $IPA_PATH đạt toàn bộ cổng kiểm tra Widget + FCM + Push Production."
