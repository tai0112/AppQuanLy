namespace LHT.Tests;

/// <summary>
/// Chuỗi kết nối SQL Server cho test tích hợp. Mật khẩu lấy từ biến môi trường (KHÔNG ghi cứng trong code):
/// MSSQL_SA_PASSWORD (cùng tên trong server/.env), tuỳ chọn LHT_TEST_SQL_SERVER (mặc định localhost,1433).
/// VD: set -a; . server/.env; set +a; dotnet test server/tests/LHT.Tests
/// </summary>
internal static class TestDb
{
    public static string ConnStr(string db)
    {
        var pw = Environment.GetEnvironmentVariable("MSSQL_SA_PASSWORD")
            ?? throw new InvalidOperationException("Thiếu biến môi trường MSSQL_SA_PASSWORD (xem server/.env) để chạy test tích hợp SQL Server");
        var server = Environment.GetEnvironmentVariable("LHT_TEST_SQL_SERVER") ?? "localhost,1433";
        return $"Server={server};Database={db};User Id=sa;Password={pw};TrustServerCertificate=True;MultipleActiveResultSets=True";
    }
}
