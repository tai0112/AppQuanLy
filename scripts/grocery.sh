#!/usr/bin/env bash
# LinTin — Đi chợ theo ngân sách: lệnh phát triển / kiểm thử trên Linux.
#
#   bash scripts/grocery.sh offline  [--budget 150000] [--people 2] [--meals 1] [--reserve 10]
#        Gợi ý giỏ từ FIXTURE (Chợ mẫu A/B): không mạng, không SQL.
#   bash scripts/grocery.sh discover [file.html /sitemap.xml ...]  → artifacts/grocery/discovery/winmart.json
#   bash scripts/grocery.sh probe    --source winmart [--catalog FILE] [--offset 0] [--limit 20] [--fixture]
#        Tải thật trang công khai (hoặc fixture), KHÔNG tạo DbContext, không ghi SQL. Báo cáo: artifacts/grocery/reports/
#   bash scripts/grocery.sh setup-dev-db
#        Tạo CSDL LinTin_Grocery_Dev (container lht-sqlserver), áp migration, tạo login riêng chỉ đọc/ghi dữ liệu → server/.grocery-dev.env
#   bash scripts/grocery.sh sync-dev [--source winmart] [--catalog FILE] [--store CODE] [--limit 20] [--fixture]
#        Một lượt có ghi SQL — CHỈ vào CSDL dev trong danh sách cho phép. --fixture: nguồn fixture-a, dữ liệu đánh dấu thử.
#   bash scripts/grocery.sh status
#   bash scripts/grocery.sh run-dev
#        Chạy liên tục như dịch vụ (lịch TẮT ở Development). Ctrl+C dừng an toàn.
#
# Mã thoát: giữ nguyên mã của worker (0 đạt · 2 cấu hình · 3 bị chặn/hoãn · 4 không có bản ghi đạt · 5 CSDL).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SERVER="$ROOT/server"
PROJ="$SERVER/src/LHT.Grocery.Worker/LHT.Grocery.Worker.csproj"
OUT="$SERVER/src/LHT.Grocery.Worker/bin/Debug/net10.0"
DLL="$OUT/LHT.Grocery.Worker.dll"
FIXTURES="$SERVER/tests/LHT.Tests/Fixtures/Grocery"
REPORTS="$ROOT/artifacts/grocery/reports"
DEV_ENV="$SERVER/.grocery-dev.env"
DEV_DB="LinTin_Grocery_Dev"
DEV_LOGIN="lintin_grocery_dev"
SQL_CONTAINER="${LINTIN_SQL_CONTAINER:-lht-sqlserver}"

export DOTNET_ENVIRONMENT="${DOTNET_ENVIRONMENT:-Development}"
export DOTNET_CLI_TELEMETRY_OPTOUT=1
export LINTIN_COMMIT="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
if [ "$DOTNET_ENVIRONMENT" != "Development" ]; then
  echo "grocery.sh chỉ dùng cho môi trường Development (DOTNET_ENVIRONMENT=$DOTNET_ENVIRONMENT)." >&2
  exit 2
fi

usage() { sed -n '2,19p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

build() {
  dotnet build "$PROJ" -m:1 -c Debug -nologo -v quiet -clp:ErrorsOnly || { echo "Build worker lỗi" >&2; exit 2; }
}

worker() { # chạy worker, giữ nguyên mã thoát
  local rc=0
  dotnet "$DLL" "$@" || rc=$?
  return $rc
}

load_dev_env() {
  if [ ! -f "$DEV_ENV" ]; then
    echo "Chưa có $DEV_ENV — chạy: bash scripts/grocery.sh setup-dev-db" >&2
    exit 2
  fi
  # shellcheck disable=SC1090
  set -a; . "$DEV_ENV"; set +a
  export ConnectionStrings__Default="$GROCERY_DEV_CS"
}

sqlcmd_sa() { # $1 = câu lệnh; mật khẩu SA lấy từ server/.env, truyền qua biến môi trường (không hiện trên dòng lệnh)
  local pw
  pw="$(grep -E '^MSSQL_SA_PASSWORD=' "$SERVER/.env" | head -1 | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//')"
  [ -n "$pw" ] || { echo "Thiếu MSSQL_SA_PASSWORD trong server/.env" >&2; exit 2; }
  docker exec -e SQLCMDPASSWORD="$pw" "$SQL_CONTAINER" /opt/mssql-tools18/bin/sqlcmd -C -S localhost -U sa -b -h -1 -W -Q "$1"
}

cmd="${1:-help}"
[ $# -gt 0 ] && shift

case "$cmd" in
  offline)
    budget=150000; people=2; meals=1; reserve=10
    while [ $# -gt 0 ]; do
      case "$1" in
        --budget) budget="$2"; shift 2 ;;
        --people) people="$2"; shift 2 ;;
        --meals) meals="$2"; shift 2 ;;
        --reserve) reserve="$2"; shift 2 ;;
        *) echo "Tham số lạ: $1" >&2; exit 2 ;;
      esac
    done
    build
    worker --offline --budget "$budget" --people "$people" --meals "$meals" --reserve "$reserve" --fixture "$FIXTURES" --report-dir "$REPORTS"
    ;;

  discover)
    args=()
    for input in "$@"; do args+=(--input "$input"); done
    build
    worker --discover-winmart --report-dir "$ROOT/artifacts/grocery/discovery" "${args[@]}"
    ;;

  probe)
    catalog=()
    source_key=""; offset=0; limit=20; fixture=()
    while [ $# -gt 0 ]; do
      case "$1" in
        --catalog) catalog=(--catalog "$2"); shift 2 ;;
        --offset) offset="$2"; shift 2 ;;
        --source) source_key="$2"; shift 2 ;;
        --limit) limit="$2"; shift 2 ;;
        --fixture) fixture=(--fixture "$FIXTURES"); shift ;;
        *) echo "Tham số lạ: $1" >&2; exit 2 ;;
      esac
    done
    [ -n "$source_key" ] || { echo "probe cần --source" >&2; exit 2; }
    build
    worker --once --dry-run --offset "$offset" --source "$source_key" --limit "$limit" "${catalog[@]}" "${fixture[@]}" --report-dir "$REPORTS"
    ;;

  setup-dev-db)
    [ -f "$SERVER/.env" ] || { echo "Thiếu server/.env (mật khẩu SA của container dev)" >&2; exit 2; }
    pw_sa="$(grep -E '^MSSQL_SA_PASSWORD=' "$SERVER/.env" | head -1 | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//')"
    echo "1/3 Áp migration vào $DEV_DB (localhost) bằng tài khoản quản trị container…"
    (cd "$SERVER" && ConnectionStrings__Default="Server=127.0.0.1,1433;Database=$DEV_DB;User Id=sa;Password=$pw_sa;TrustServerCertificate=True" \
      dotnet ef database update --project src/LHT.Infrastructure --startup-project src/LHT.Api >/dev/null)
    unset pw_sa
    echo "2/3 Tạo login riêng $DEV_LOGIN (chỉ db_datareader + db_datawriter, không DDL)…"
    if [ -f "$DEV_ENV" ]; then
      pw="$(grep -E '^GROCERY_DEV_PASSWORD=' "$DEV_ENV" | cut -d= -f2- | tr -d "'")"
    else
      pw="Lg_$(openssl rand -hex 12)_A9"
    fi
    sqlcmd_sa "
IF NOT EXISTS (SELECT 1 FROM sys.server_principals WHERE name = N'$DEV_LOGIN')
  CREATE LOGIN [$DEV_LOGIN] WITH PASSWORD = N'$pw', CHECK_POLICY = ON, DEFAULT_DATABASE = [$DEV_DB];
ELSE
  ALTER LOGIN [$DEV_LOGIN] WITH PASSWORD = N'$pw';
USE [$DEV_DB];
IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = N'$DEV_LOGIN') CREATE USER [$DEV_LOGIN] FOR LOGIN [$DEV_LOGIN];
ALTER ROLE db_datareader ADD MEMBER [$DEV_LOGIN];
ALTER ROLE db_datawriter ADD MEMBER [$DEV_LOGIN];" >/dev/null
    echo "3/3 Ghi $DEV_ENV (chmod 600, đã nằm trong .gitignore)"
    umask 077
    cat > "$DEV_ENV" <<EOF
# Sinh bởi scripts/grocery.sh setup-dev-db — KHÔNG commit. Chỉ dùng cho CSDL dev cục bộ.
GROCERY_DEV_PASSWORD='$pw'
GROCERY_DEV_CS='Server=127.0.0.1,1433;Database=$DEV_DB;User Id=$DEV_LOGIN;Password=$pw;TrustServerCertificate=True;Application Name=LinTinGroceryDev'
EOF
    chmod 600 "$DEV_ENV"
    echo "Xong: CSDL $DEV_DB, login $DEV_LOGIN."
    ;;

  sync-dev)
    catalog=()
    source_key=""; limit=""; fixture=0; store=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --catalog) catalog=(--catalog "$2"); shift 2 ;;
        --source) source_key="$2"; shift 2 ;;
        --store) store="$2"; shift 2 ;;
        --limit) limit="$2"; shift 2 ;;
        --fixture) fixture=1; shift ;;
        *) echo "Tham số lạ: $1" >&2; exit 2 ;;
      esac
    done
    load_dev_env
    build
    args=(--once --require-dev-db --bootstrap-dev --report-dir "$REPORTS")
    if [ "$fixture" = 1 ]; then
      source_key="${source_key:-fixture-a}"
      args+=(--fixture "$FIXTURES")
    else
      source_key="${source_key:-winmart}"
    fi
    args+=(--source "$source_key")
    [ -n "$limit" ] && args+=(--limit "$limit")
    [ -n "$store" ] && args+=(--store "$store")
    worker "${args[@]}" "${catalog[@]}"
    ;;

  status)
    load_dev_env
    build
    worker --status
    ;;

  run-dev)
    load_dev_env
    build
    fixture=()
    [ "${1:-}" = "--fixture" ] && fixture=(--fixture "$FIXTURES")
    worker --loop --require-dev-db "${fixture[@]}"
    ;;

  help|-h|--help) usage ;;
  *) echo "Lệnh lạ: $cmd" >&2; usage >&2; exit 2 ;;
esac
