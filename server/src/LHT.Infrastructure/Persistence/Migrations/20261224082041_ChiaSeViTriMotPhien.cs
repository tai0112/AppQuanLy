using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <summary>
    /// MAP-01: tối đa MỘT phiên chia sẻ vị trí chưa dừng, chưa xoá / người (unique filtered index). Chỉ THÊM index; trước đó một bước dữ liệu
    /// dọn các nhóm trùng (giữ lịch sử, không xoá dòng nào). Down chỉ gỡ index — phiên đã đánh dấu dừng vẫn dừng.
    /// Kiểm tra trước trên bản sao: <c>database/KiemTra_20261224_ChiaSeViTri_Trung.sql</c>; hướng dẫn: docs/map/HANDOVER.md §15.
    /// </summary>
    public partial class ChiaSeViTriMotPhien : Migration
    {
        /// <summary>
        /// Chỉ chạm các chủ có HƠN MỘT phiên chưa dừng, chưa xoá:
        ///  1) phiên đã quá hạn (HetHanLuc &lt;= giờ máy chủ) → dừng "hết hạn" (LyDoDung = 2) đúng tại hạn cuối;
        ///  2) còn lại giữ phiên tạo sau cùng theo giờ máy chủ (NgayTao, bằng nhau thì Id lớn hơn theo thứ tự của SQL Server), các phiên khác →
        ///     dừng "thay phiên mới" (LyDoDung = 3) lúc chạy migration.
        /// Phiên bị dừng được xoá toạ độ / tạm dừng như khi dừng bình thường. Bảng bị khoá độc quyền tới hết transaction của migration để không có
        /// lệnh ghi xen vào giữa bước dọn và lúc tạo index; nếu vẫn còn nhóm trùng thì DỪNG migration với thông báo rõ (không tạo index nửa vời).
        /// </summary>
        internal const string StopDuplicatesSql = """
            DECLARE @khoa int;
            SELECT @khoa = COUNT(*) FROM [ChiaSeViTri] WITH (TABLOCKX, HOLDLOCK);
            DECLARE @now datetimeoffset = TODATETIMEOFFSET(SYSUTCDATETIME(), 0);

            UPDATE s SET [DungLuc] = s.[HetHanLuc], [LyDoDung] = 2, [ViDo] = NULL, [KinhDo] = NULL, [SaiSoMet] = NULL,
                [TamDungLuc] = NULL, [LyDoTamDung] = NULL, [NgayCapNhat] = @now
            FROM [ChiaSeViTri] s
            WHERE s.[DungLuc] IS NULL AND s.[NgayXoa] IS NULL AND s.[HetHanLuc] <= @now
              AND s.[NguoiDungId] IN (SELECT [NguoiDungId] FROM [ChiaSeViTri] WHERE [DungLuc] IS NULL AND [NgayXoa] IS NULL
                                      GROUP BY [NguoiDungId] HAVING COUNT(*) > 1);

            WITH xep AS (
                SELECT [Id], ROW_NUMBER() OVER (PARTITION BY [NguoiDungId] ORDER BY [NgayTao] DESC, [Id] DESC) AS thu_tu
                FROM [ChiaSeViTri] WHERE [DungLuc] IS NULL AND [NgayXoa] IS NULL)
            UPDATE s SET [DungLuc] = @now, [LyDoDung] = 3, [ViDo] = NULL, [KinhDo] = NULL, [SaiSoMet] = NULL,
                [TamDungLuc] = NULL, [LyDoTamDung] = NULL, [NgayCapNhat] = @now
            FROM [ChiaSeViTri] s JOIN xep ON xep.[Id] = s.[Id]
            WHERE xep.thu_tu > 1;

            IF EXISTS (SELECT 1 FROM [ChiaSeViTri] WHERE [DungLuc] IS NULL AND [NgayXoa] IS NULL GROUP BY [NguoiDungId] HAVING COUNT(*) > 1)
                THROW 51001, N'MAP-01: không xác định được phiên chia sẻ vị trí hợp lệ duy nhất cho mỗi người dùng — dừng migration ChiaSeViTriMotPhien. Chạy database/KiemTra_20261224_ChiaSeViTri_Trung.sql để xem nhóm trùng.', 1;
            """;

        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.Sql(StopDuplicatesSql);

            migrationBuilder.CreateIndex(
                name: "UX_ChiaSeViTri_NguoiDungId_DangChay",
                table: "ChiaSeViTri",
                column: "NguoiDungId",
                unique: true,
                filter: "[DungLuc] IS NULL AND [NgayXoa] IS NULL");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            // Chỉ gỡ ràng buộc. KHÔNG đụng dữ liệu: phiên đã dừng ở Up vẫn dừng (không hồi sinh chia sẻ).
            migrationBuilder.DropIndex(
                name: "UX_ChiaSeViTri_NguoiDungId_DangChay",
                table: "ChiaSeViTri");
        }
    }
}
