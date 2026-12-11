#!/usr/bin/env bash
# Build → kiểm tra → đưa APK lên máy chủ → thử tải về → công bố bản cập nhật Android của LinTin.
#
#   scripts/publish-android.sh --notes "Sửa lỗi ..."            build + kiểm tra + phát lên máy chủ mặc định
#   scripts/publish-android.sh --dry-run                       chỉ build + kiểm tra chữ ký/package/version (không gửi gì)
#   scripts/publish-android.sh --apk path.apk --notes-file x   dùng APK có sẵn (VD artifact CI), bỏ bước build
#   scripts/publish-android.sh --server http://localhost:5000  máy chủ khác (thử nghiệm)
#
# Biến môi trường:
#   LINTIN_EXPECTED_CERT_SHA256  fingerprint chứng chỉ ký đã duyệt (mặc định: khoá đã ký mọi APK đã phát, xem docs/android-release.md)
#   LINTIN_ADMIN_LOGIN / LINTIN_ADMIN_PASSWORD  tài khoản có quyền QUAN_TRI.PHAT_HANH_APP (thiếu mật khẩu → hỏi, không hiện)
#   LINTIN_ACCESS_TOKEN          thay cho đăng nhập (token ngắn hạn)
#   ANDROID_HOME / ANDROID_SDK_ROOT, JAVA_HOME, FLUTTER  (mặc định theo máy dev: ~/android/sdk, ~/android/jdk, ~/flutter/bin/flutter)
#   Ký release: android/key.properties hoặc LINTIN_KEYSTORE_PATH/… (Gradle tự dừng nếu thiếu).
#
# Lỗi ở bất kỳ bước nào → dừng, bản đang phát (latest) giữ nguyên.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/app"
PACKAGE="vn.lht.lht_money"
APPROVED_CERT_DEFAULT="3f5cfd7691e2301bf853b86ee715654266612e145c88ffcec4683ae1ef34fbde"
EXPECTED_CERT="$(echo "${LINTIN_EXPECTED_CERT_SHA256:-$APPROVED_CERT_DEFAULT}" | tr -d ': ' | tr 'A-F' 'a-f')"
MAX_BYTES=$((100 * 1024 * 1024))
SERVER="https://api.lehuutai.xyz"
NOTES=""
APK=""
DRY_RUN=0

die() { echo "✖ $*" >&2; exit 1; }
step() { echo "▶ $*"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --server) SERVER="${2%/}"; shift 2 ;;
    --notes) NOTES="$2"; shift 2 ;;
    --notes-file) NOTES="$(cat "$2")"; shift 2 ;;
    --apk) APK="$2"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) die "Tham số lạ: $1" ;;
  esac
done

SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/android/sdk}}"
[ -d "$HOME/android/jdk" ] && export JAVA_HOME="${JAVA_HOME:-$HOME/android/jdk}"
[ -n "${JAVA_HOME:-}" ] && export PATH="$JAVA_HOME/bin:$PATH"
BT="$(ls -d "$SDK"/build-tools/* 2>/dev/null | sort -V | tail -1)"
[ -n "$BT" ] && [ -x "$BT/apksigner" ] && [ -x "$BT/aapt2" ] || die "Không thấy Android build-tools (apksigner, aapt2) trong $SDK"
FLUTTER="${FLUTTER:-$(command -v flutter || echo "$HOME/flutter/bin/flutter")}"

# ── 1. Build ─────────────────────────────────────────────────────────────────────────────────────────────────────
if [ -z "$APK" ]; then
  step "Build APK release (arm + arm64, universal — không split-per-abi)"
  (cd "$APP" && "$FLUTTER" build apk --release --target-platform android-arm,android-arm64)
  APK="$APP/build/app/outputs/flutter-apk/app-release.apk"
fi
[ -f "$APK" ] || die "Không thấy APK: $APK"

# ── 2. Kiểm tra chữ ký / package / version ──────────────────────────────────────────────────────────────────────
step "Kiểm tra chữ ký"
CERTS="$("$BT/apksigner" verify --print-certs "$APK" 2>&1)" || die "apksigner verify thất bại:\n$CERTS"
SIGNERS="$(echo "$CERTS" | grep -E '^Signer #[0-9]+ certificate SHA-256 digest' | awk '{print $NF}' | sort -u)"
[ "$(echo "$SIGNERS" | wc -l)" = "1" ] || die "APK có nhiều signer: $SIGNERS"
[ "$SIGNERS" = "$EXPECTED_CERT" ] || die "Chứng chỉ ký $SIGNERS khác fingerprint đã duyệt $EXPECTED_CERT — KHÔNG phát (người dùng cũ sẽ không cài đè được)."

BADGING="$("$BT/aapt2" dump badging "$APK" | awk 'NR == 1')" || die "aapt2 không đọc được APK"
PKG="$(echo "$BADGING" | sed -n "s/^package: name='\([^']*\)'.*/\1/p")"
VC="$(echo "$BADGING" | sed -n "s/.* versionCode='\([0-9]*\)'.*/\1/p")"
VN="$(echo "$BADGING" | sed -n "s/.* versionName='\([^']*\)'.*/\1/p")"
[ "$PKG" = "$PACKAGE" ] || die "Package $PKG ≠ $PACKAGE"
[ -n "$VC" ] && [ -n "$VN" ] || die "Không đọc được versionCode/versionName"
SIZE="$(stat -c %s "$APK")"
[ "$SIZE" -le "$MAX_BYTES" ] || die "APK $SIZE byte vượt giới hạn $MAX_BYTES (Cloudflare chặn upload > 100 MB)"
SHA="$(sha256sum "$APK" | awk '{print $1}')"
echo "  package=$PKG versionName=$VN versionCode=$VC size=$SIZE"
echo "  cert=$SIGNERS"
echo "  sha256=$SHA"

OUT="$ROOT/dist/android"
mkdir -p "$OUT"
NAMED="$OUT/LinTin-$VN-$VC.apk"
[ "$(realpath "$APK")" = "$(realpath -m "$NAMED")" ] || cp "$APK" "$NAMED"
echo "$SHA  LinTin-$VN-$VC.apk" > "$NAMED.sha256"
echo "  artifact: $NAMED"

if [ "$DRY_RUN" = 1 ]; then
  echo "✔ Dry run: APK hợp lệ, chưa gửi lên máy chủ."
  exit 0
fi

# ── 3. Đưa lên máy chủ ──────────────────────────────────────────────────────────────────────────────────────────
case "$SERVER" in https://*) ;; http://localhost*|http://127.0.0.1*) ;; *) die "Máy chủ phải dùng HTTPS: $SERVER" ;; esac
API="$SERVER/api/v1/app-updates/android"

step "Bản đang phát trên $SERVER"
CUR="$(curl -fsS "$API/latest" | jq -r '.data.versionCode // 0')" || die "Không đọc được manifest hiện tại"
echo "  latest versionCode=$CUR"
[ "$VC" -gt "$CUR" ] || die "versionCode $VC phải lớn hơn bản đang phát $CUR — tăng số build trong pubspec.yaml"

TOKEN="${LINTIN_ACCESS_TOKEN:-}"
if [ -z "$TOKEN" ]; then
  LOGIN="${LINTIN_ADMIN_LOGIN:-}"
  [ -n "$LOGIN" ] || read -rp "Tài khoản quản trị: " LOGIN
  PASS="${LINTIN_ADMIN_PASSWORD:-}"
  [ -n "$PASS" ] || { read -rsp "Mật khẩu: " PASS; echo; }
  TOKEN="$(jq -n --arg l "$LOGIN" --arg p "$PASS" '{login:$l,password:$p}' \
    | curl -fsS -H 'content-type: application/json' --data-binary @- "$SERVER/api/v1/auth/login" | jq -r '.data.accessToken // empty')" \
    || die "Đăng nhập thất bại"
  unset PASS
  [ -n "$TOKEN" ] || die "Đăng nhập thất bại"
fi
AUTH=(-H "authorization: Bearer $TOKEN")

call() { # call METHOD URL [curl args...] → in body; lỗi HTTP → dừng kèm thông báo máy chủ
  local method="$1" url="$2"; shift 2
  local body code
  body="$(curl -sS -X "$method" "${AUTH[@]}" -w '\n%{http_code}' "$@" "$url")" || die "Không gọi được $url"
  code="${body##*$'\n'}"; body="${body%$'\n'*}"
  [ "$code" -ge 200 ] && [ "$code" -lt 300 ] || die "$method $url → $code: $(echo "$body" | jq -r '.error.message // .' 2>/dev/null)"
  echo "$body"
}

step "Khai báo bản $VN ($VC)"
jq -n --argjson vc "$VC" --arg vn "$VN" --argjson size "$SIZE" --arg sha "$SHA" --arg notes "$NOTES" \
  '{versionCode:$vc, versionName:$vn, sizeBytes:$size, sha256:$sha, releaseNotes:(if $notes == "" then null else $notes end)}' \
  | call POST "$API/releases" -H 'content-type: application/json' --data-binary @- >/dev/null

step "Tải APK lên"
REL="$(call PUT "$API/releases/$VC/apk" -H "content-type: application/vnd.android.package-archive" --data-binary @"$APK")"
FILE="$(echo "$REL" | jq -r '.data.fileName')"

step "Thử tải về từ URL công khai và đối chiếu SHA-256"
URL="$SERVER/downloads/android/$VC/$FILE"
GOT="$(curl -fsSL "$URL" | sha256sum | awk '{print $1}')" || die "Không tải được $URL"
[ "$GOT" = "$SHA" ] || die "Tải về sai SHA-256 ($GOT) — chưa công bố"

step "Công bố"
call POST "$API/releases/$VC/publish" >/dev/null
NOW="$(curl -fsS "$API/latest" | jq -r '.data.versionCode')"
[ "$NOW" = "$VC" ] || die "Manifest latest = $NOW, không phải $VC"
echo "✔ Đã phát LinTin $VN ($VC): $URL"
