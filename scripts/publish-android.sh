#!/usr/bin/env bash
# Build → kiểm tra → đưa APK lên máy chủ → thử tải về → công bố bản cập nhật Android của LinTin.
#
#   scripts/publish-android.sh --notes "Sửa lỗi ..."            build + kiểm tra + phát lên máy chủ mặc định
#   scripts/publish-android.sh --dry-run                       chỉ build + kiểm tra chữ ký/package/version (không gửi gì)
#   scripts/publish-android.sh --apk path.apk --notes-file x   dùng APK có sẵn (VD artifact CI), bỏ bước build
#   scripts/publish-android.sh --server http://localhost:5000  máy chủ khác (thử nghiệm)
#   scripts/publish-android.sh --no-split                      chỉ APK universal (bỏ APK theo ABI)
#
# Mặc định build APK universal (ARM32+ARM64) + APK riêng từng ABI (nhẹ hơn ~40%), cùng versionCode; app tự chọn APK theo ABI.
# Số build trong pubspec.yaml không lớn hơn bản đang phát → tự dùng số kế tiếp (--build-name/--build-number, không sửa pubspec).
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
SPLIT=1
OFFSET=2000 # khớp app/android/app/build.gradle.kts (versionCode = 2000 + số build)

die() { echo "✖ $*" >&2; exit 1; }
step() { echo "▶ $*"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --server) SERVER="${2%/}"; shift 2 ;;
    --notes) NOTES="$2"; shift 2 ;;
    --notes-file) NOTES="$(cat "$2")"; shift 2 ;;
    --apk) APK="$2"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    --no-split) SPLIT=0; shift ;;
    -h|--help) sed -n '2,24p' "$0"; exit 0 ;;
    *) die "Tham số lạ: $1" ;;
  esac
done

SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/android/sdk}}"
[ -d "$HOME/android/jdk" ] && export JAVA_HOME="${JAVA_HOME:-$HOME/android/jdk}"
[ -n "${JAVA_HOME:-}" ] && export PATH="$JAVA_HOME/bin:$PATH"
BT="$(ls -d "$SDK"/build-tools/* 2>/dev/null | sort -V | tail -1)"
[ -n "$BT" ] && [ -x "$BT/apksigner" ] && [ -x "$BT/aapt2" ] || die "Không thấy Android build-tools (apksigner, aapt2) trong $SDK"
FLUTTER="${FLUTTER:-$(command -v flutter || echo "$HOME/flutter/bin/flutter")}"

declare -A ABI_APK=()

# ── 1. Build ─────────────────────────────────────────────────────────────────────────────────────────────────────
if [ -z "$APK" ]; then
  BUILD_ARGS=()
  PUB="$(sed -n 's/^version:[[:space:]]*\([0-9]*\.[0-9]*\.[0-9]*\)[^+[:space:]]*+\([0-9]*\).*/\1 \2/p' "$APP/pubspec.yaml" | head -1)"
  if [ -n "$PUB" ] && command -v jq >/dev/null; then
    read -r PUB_NAME PUB_BUILD <<<"$PUB"
    LATEST_JSON="$(curl -fsS "${SERVER%/}/api/v1/app-updates/android/latest" 2>/dev/null || true)"
    SRV_VC="$(echo "$LATEST_JSON" | jq -r '.data.versionCode // 0' 2>/dev/null || echo 0)"
    SRV_NAME="$(echo "$LATEST_JSON" | jq -r '.data.versionName // ""' 2>/dev/null | grep -oE '^[0-9]+\.[0-9]+\.[0-9]+' || true)"
    if [ "${SRV_VC:-0}" -ge $((PUB_BUILD + OFFSET)) ]; then
      NEW_BUILD=$((SRV_VC - OFFSET + 1))
      NEW_NAME="$PUB_NAME"
      if [ -n "$SRV_NAME" ] && [ "$(printf '%s\n%s\n' "$SRV_NAME" "$PUB_NAME" | sort -V | tail -1)" = "$SRV_NAME" ]; then
        IFS=. read -r MA MI PA <<<"$SRV_NAME"; NEW_NAME="$MA.$MI.$((PA + 1))"
      fi
      echo "  Máy chủ đang phát versionCode $SRV_VC ≥ pubspec ($PUB_NAME+$PUB_BUILD) → tự dùng $NEW_NAME+$NEW_BUILD"
      BUILD_ARGS=(--build-name "$NEW_NAME" --build-number "$NEW_BUILD")
    fi
  fi
  OUTDIR="$APP/build/app/outputs/flutter-apk"
  rm -f "$OUTDIR"/app-*release.apk
  step "Build APK release universal (arm + arm64)"
  (cd "$APP" && "$FLUTTER" build apk --release --target-platform android-arm,android-arm64 "${BUILD_ARGS[@]}")
  APK="$OUTDIR/app-release.apk"
  if [ "$SPLIT" = 1 ]; then
    step "Build APK theo ABI (arm64-v8a, armeabi-v7a)"
    (cd "$APP" && "$FLUTTER" build apk --release --split-per-abi --target-platform android-arm,android-arm64 "${BUILD_ARGS[@]}")
    for abi in arm64-v8a armeabi-v7a; do
      [ -f "$OUTDIR/app-$abi-release.apk" ] || die "Không thấy APK $abi sau khi build"
      ABI_APK[$abi]="$OUTDIR/app-$abi-release.apk"
    done
  fi
fi
[ -f "$APK" ] || die "Không thấy APK: $APK"

# ── 2. Kiểm tra chữ ký / package / version ──────────────────────────────────────────────────────────────────────
step "Kiểm tra chữ ký"
# inspect APK → đặt I_VC I_VN I_SIZE I_SHA I_NATIVE; sai chữ ký / package / quá lớn → dừng
inspect() {
  local apk="$1" certs signers badging
  certs="$("$BT/apksigner" verify --print-certs "$apk" 2>&1)" || die "apksigner verify thất bại ($apk):\n$certs"
  signers="$(echo "$certs" | grep -E '^Signer #[0-9]+ certificate SHA-256 digest' | awk '{print $NF}' | sort -u)"
  [ "$(echo "$signers" | wc -l)" = "1" ] || die "APK có nhiều signer: $signers"
  [ "$signers" = "$EXPECTED_CERT" ] || die "Chứng chỉ ký $signers khác fingerprint đã duyệt $EXPECTED_CERT — KHÔNG phát (người dùng cũ sẽ không cài đè được)."
  badging="$("$BT/aapt2" dump badging "$apk")" || die "aapt2 không đọc được $apk"
  local first; first="$(echo "$badging" | awk 'NR == 1')"
  local pkg; pkg="$(echo "$first" | sed -n "s/^package: name='\([^']*\)'.*/\1/p")"
  I_VC="$(echo "$first" | sed -n "s/.* versionCode='\([0-9]*\)'.*/\1/p")"
  I_VN="$(echo "$first" | sed -n "s/.* versionName='\([^']*\)'.*/\1/p")"
  I_NATIVE="$(echo "$badging" | sed -n "s/^native-code: //p" | tr -d "'")"
  [ "$pkg" = "$PACKAGE" ] || die "Package $pkg ≠ $PACKAGE"
  [ -n "$I_VC" ] && [ -n "$I_VN" ] || die "Không đọc được versionCode/versionName"
  I_SIZE="$(stat -c %s "$apk")"
  [ "$I_SIZE" -le "$MAX_BYTES" ] || die "APK $I_SIZE byte vượt giới hạn $MAX_BYTES (Cloudflare chặn upload > 100 MB)"
  I_SHA="$(sha256sum "$apk" | awk '{print $1}')"
  SIGNERS="$signers"
}

inspect "$APK"
VC="$I_VC"; VN="$I_VN"; SIZE="$I_SIZE"; SHA="$I_SHA"
echo "  package=$PACKAGE versionName=$VN versionCode=$VC size=$SIZE"
echo "  cert=$SIGNERS"
echo "  sha256=$SHA"

OUT="$ROOT/dist/android"
mkdir -p "$OUT"
NAMED="$OUT/LinTin-$VN-$VC.apk"
[ "$(realpath "$APK")" = "$(realpath -m "$NAMED")" ] || cp "$APK" "$NAMED"
echo "$SHA  LinTin-$VN-$VC.apk" > "$NAMED.sha256"
echo "  artifact: $NAMED"

ARTS_JSON="[]"
declare -A ABI_FILE=() ABI_SHA=()
for abi in "${!ABI_APK[@]}"; do
  inspect "${ABI_APK[$abi]}"
  # Mọi APK của một đợt phát cùng versionCode/versionName: máy đã cài APK ABI vẫn cài đè được bản universal sau và ngược lại
  [ "$I_VC" = "$VC" ] && [ "$I_VN" = "$VN" ] || die "APK $abi có version $I_VN/$I_VC khác universal $VN/$VC"
  [ "$I_NATIVE" = "$abi" ] || die "APK $abi chứa native-code: $I_NATIVE"
  F="$OUT/LinTin-$VN-$VC-$abi.apk"
  cp "${ABI_APK[$abi]}" "$F"
  echo "$I_SHA  LinTin-$VN-$VC-$abi.apk" > "$F.sha256"
  echo "  $abi: size=$I_SIZE (nhẹ hơn universal $((100 - 100 * I_SIZE / SIZE))%) sha256=$I_SHA"
  ABI_FILE[$abi]="$F"; ABI_SHA[$abi]="$I_SHA"
  ARTS_JSON="$(echo "$ARTS_JSON" | jq -c --arg abi "$abi" --argjson size "$I_SIZE" --arg sha "$I_SHA" '. + [{abi:$abi, sizeBytes:$size, sha256:$sha}]')"
done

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
jq -n --argjson vc "$VC" --arg vn "$VN" --argjson size "$SIZE" --arg sha "$SHA" --arg notes "$NOTES" --argjson arts "$ARTS_JSON" \
  '{versionCode:$vc, versionName:$vn, sizeBytes:$size, sha256:$sha, releaseNotes:(if $notes == "" then null else $notes end), artifacts:$arts}' \
  | call POST "$API/releases" -H 'content-type: application/json' --data-binary @- >/dev/null

step "Tải APK universal lên"
REL="$(call PUT "$API/releases/$VC/apk" -H "content-type: application/vnd.android.package-archive" --data-binary @"$APK")"
for abi in "${!ABI_FILE[@]}"; do
  step "Tải APK $abi lên"
  REL="$(call PUT "$API/releases/$VC/apk?abi=$abi" -H "content-type: application/vnd.android.package-archive" --data-binary @"${ABI_FILE[$abi]}")"
done
FILE="$(echo "$REL" | jq -r '.data.fileName')"

# Thử tải từng tệp qua URL công khai (qua Cloudflare nếu có) trước khi công bố
check_download() { # nhãn tên-tệp sha
  local url="$SERVER/downloads/android/$VC/$2" tmp got stat
  step "Thử tải $1 từ URL công khai và đối chiếu SHA-256"
  tmp="$(mktemp)"
  stat="$(curl -fsSL -D "$tmp.h" -o "$tmp" -w '%{size_download} %{time_total}' "$url")" || { rm -f "$tmp" "$tmp.h"; die "Không tải được $url"; }
  got="$(sha256sum "$tmp" | awk '{print $1}')"
  echo "  $(echo "$stat" | awk '{printf "%.1f MB trong %.1f giây", $1/1048576, $2}') $(grep -i '^cf-cache-status' "$tmp.h" | tr -d '\r' || true)"
  rm -f "$tmp" "$tmp.h"
  [ "$got" = "$3" ] || die "Tải về $1 sai SHA-256 ($got) — chưa công bố"
}
check_download universal "$FILE" "$SHA"
for abi in "${!ABI_FILE[@]}"; do
  AF="$(echo "$REL" | jq -r --arg abi "$abi" '.data.artifacts[]? | select(.abi == $abi) | .fileName')"
  [ -n "$AF" ] || die "Máy chủ không trả về tệp APK $abi"
  check_download "$abi" "$AF" "${ABI_SHA[$abi]}"
done
URL="$SERVER/downloads/android/$VC/$FILE"

step "Công bố"
call POST "$API/releases/$VC/publish" >/dev/null
NOW="$(curl -fsS "$API/latest" | jq -r '.data.versionCode')"
[ "$NOW" = "$VC" ] || die "Manifest latest = $NOW, không phải $VC"
echo "✔ Đã phát LinTin $VN ($VC): $URL"
