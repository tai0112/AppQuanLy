#!/usr/bin/env bash
# Kiểm tra provisioning profile đã cài trên máy macOS trước khi archive.
# Chỉ kiểm tra metadata/entitlements cần thiết, không in toàn bộ profile hay bí mật.
set -euo pipefail

TEAM_ID="LW3CBN8949"
APP_GROUP="group.vn.lht.money"
RUNNER_APP_ID="${TEAM_ID}.vn.lht.lintin"
WIDGET_APP_ID="${TEAM_ID}.vn.lht.lintin.LHTWidget"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

found_runner=0
found_widget=0
NOW_EPOCH="$(date -u +%s)"

check_profile() {
  local prof="$1"
  local plist="$TMP_DIR/profile.plist"
  security cms -D -i "$prof" > "$plist" 2>/dev/null || return 0

  local team app_id exp_str exp_epoch aps groups
  team=$(/usr/libexec/PlistBuddy -c "Print :TeamIdentifier:0" "$plist" 2>/dev/null || true)
  app_id=$(/usr/libexec/PlistBuddy -c "Print :Entitlements:application-identifier" "$plist" 2>/dev/null || true)
  exp_str=$(/usr/libexec/PlistBuddy -c "Print :ExpirationDate" "$plist" 2>/dev/null || true)
  aps=$(/usr/libexec/PlistBuddy -c "Print :Entitlements:aps-environment" "$plist" 2>/dev/null || true)
  groups=$(/usr/libexec/PlistBuddy -c "Print :Entitlements:com.apple.security.application-groups" "$plist" 2>/dev/null || true)

  if [ -n "$exp_str" ]; then
    exp_epoch=$(date -jf "%a %b %d %H:%M:%S %Z %Y" "$exp_str" +%s 2>/dev/null || echo 0)
    if [ "$exp_epoch" -gt 0 ] && [ "$exp_epoch" -le "$NOW_EPOCH" ]; then
      echo "WARN: Bỏ qua profile đã hết hạn cho $app_id ($exp_str)" >&2
      return 0
    fi
  fi

  [ "$team" = "$TEAM_ID" ] || return 0

  if [ "$app_id" = "$RUNNER_APP_ID" ]; then
    if [[ "$groups" != *"$APP_GROUP"* ]]; then
      echo "ERROR: Profile cho Runner ($RUNNER_APP_ID) thiếu App Group '$APP_GROUP'. Hãy bật App Groups trên Apple Developer Portal và tạo lại profile lintin_app_store_push." >&2
      exit 1
    fi
    if [ "$aps" != "production" ]; then
      echo "ERROR: Profile cho Runner ($RUNNER_APP_ID) có aps-environment='$aps' (cần 'production'). Hãy bật Push Notifications và tạo lại profile lintin_app_store_push." >&2
      exit 1
    fi
    found_runner=1
    echo "OK: Profile Runner hợp lệ (Team=$team, AppGroup=$APP_GROUP, aps-environment=$aps)"
  elif [ "$app_id" = "$WIDGET_APP_ID" ]; then
    if [[ "$groups" != *"$APP_GROUP"* ]]; then
      echo "ERROR: Profile cho LHTWidget ($WIDGET_APP_ID) thiếu App Group '$APP_GROUP'. Hãy bật App Groups trên Apple Developer Portal và tạo lại profile lintin_widget_app_store." >&2
      exit 1
    fi
    found_widget=1
    echo "OK: Profile LHTWidget hợp lệ (Team=$team, AppGroup=$APP_GROUP)"
  fi
}

shopt -s nullglob
for dir in "$HOME/Library/MobileDevice/Provisioning Profiles" "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"; do
  [ -d "$dir" ] || continue
  for p in "$dir"/*.mobileprovision; do
    check_profile "$p"
  done
done

if [ "$found_runner" -ne 1 ]; then
  echo "ERROR: Không tìm thấy profile hợp lệ cho Runner ($RUNNER_APP_ID) với Push (production) + App Group ($APP_GROUP)." >&2
  exit 1
fi
if [ "$found_widget" -ne 1 ]; then
  echo "ERROR: Không tìm thấy profile hợp lệ cho LHTWidget ($WIDGET_APP_ID) với App Group ($APP_GROUP)." >&2
  exit 1
fi
