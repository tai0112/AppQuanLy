#!/usr/bin/env bash
# Đóng gói worker Đi chợ cho Windows Server (win-x64, self-contained — máy chủ không cần cài .NET runtime).
# Chạy trên Linux: KHÔNG chạy exe Windows, chỉ build + nén. Kết quả:
#   artifacts/grocery/LinTinGrocery-win-x64-<commit>.zip  và  .zip.sha256
# Gói KHÔNG chứa: appsettings.Development.json, user-secrets, chuỗi kết nối, fixture, log, .pdb.
# Cài trên máy chủ: giải nén → PowerShell (Admin) → scripts\Install-LinTinGrocery.ps1 (xem docs/GROCERY.md).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJ="$ROOT/server/src/LHT.Grocery.Worker/LHT.Grocery.Worker.csproj"
OUT_ROOT="$ROOT/artifacts/grocery"
STAGE="$OUT_ROOT/publish/win-x64"
COMMIT="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
DIRTY=""
git -C "$ROOT" diff --quiet 2>/dev/null || DIRTY="-dirty"
NAME="LinTinGrocery-win-x64-${COMMIT}${DIRTY}"

export DOTNET_CLI_TELEMETRY_OPTOUT=1
rm -rf "$STAGE"
mkdir -p "$STAGE" "$OUT_ROOT"

echo "1/4 dotnet publish win-x64 self-contained (Release)…"
dotnet publish "$PROJ" -c Release -r win-x64 --self-contained true \
  -p:PublishSingleFile=false -p:DebugType=None -p:DebugSymbols=false \
  -p:InformationalVersion="1.0.0+${COMMIT}${DIRTY}" \
  -o "$STAGE/app" -nologo -v quiet

echo "2/4 Loại tệp không được phát hành…"
rm -f "$STAGE/app/appsettings.Development.json" "$STAGE/app/"*.pdb
rm -rf "$STAGE/app/logs"
# Không có chuỗi kết nối thật trong gói: appsettings.json chỉ có ConnectionStrings:Default rỗng
if python3 -c 'import json,sys; sys.exit(0 if (json.load(open(sys.argv[1])).get("ConnectionStrings") or {}).get("Default") else 1)' "$STAGE/app/appsettings.json"; then
  echo "[LỖI] appsettings.json trong gói có chuỗi kết nối — dừng." >&2
  exit 3
fi
if grep -rIl --include='*.json' -iE 'password=|pwd=' "$STAGE/app" >/dev/null 2>&1; then
  echo "[LỖI] Gói có tệp json chứa mật khẩu — dừng." >&2
  exit 3
fi

echo "3/4 Thêm script cài đặt Windows…"
mkdir -p "$STAGE/scripts"
cp "$ROOT/scripts/windows/grocery/"*.ps1 "$STAGE/scripts/"
cat > "$STAGE/VERSION.txt" <<EOF
LinTin Grocery Worker
commit: ${COMMIT}${DIRTY}
built:  $(date -u +%Y-%m-%dT%H:%M:%SZ) (Linux, dotnet publish -r win-x64 --self-contained)
EOF

echo "4/4 Nén + SHA-256…"
ZIP="$OUT_ROOT/$NAME.zip"
rm -f "$ZIP" "$ZIP.sha256"
(cd "$STAGE" && zip -qr "$ZIP" .)
(cd "$OUT_ROOT" && sha256sum "$NAME.zip" > "$NAME.zip.sha256")
echo "Xong: $ZIP"
cat "$ZIP.sha256"
du -h "$ZIP" | cut -f1 | sed 's/^/Dung lượng: /'
