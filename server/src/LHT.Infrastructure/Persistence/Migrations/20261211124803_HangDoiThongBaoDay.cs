using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class HangDoiThongBaoDay : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "HangDoiThongBaoDay",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    TinNhanId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Tin nhắn cần báo"),
                    NguoiNhanId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người nhận thông báo"),
                    SoLanThu = table.Column<int>(type: "int", nullable: false, comment: "Số lần đã nhận việc gửi"),
                    ThuLaiLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sớm nhất được gửi / thử lại (UTC)"),
                    MaNhanViec = table.Column<Guid>(type: "uniqueidentifier", nullable: true, comment: "Mã lượt worker đang giữ việc, NULL = chưa ai nhận"),
                    GiuViecDen = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Hạn giữ việc (UTC): quá hạn mà chưa xong thì worker khác được nhận lại"),
                    DaGuiLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm hoàn tất (đã gửi hoặc bỏ qua theo cài đặt người nhận), NULL = chưa xong"),
                    BoCuocLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm bỏ cuộc sau quá số lần thử, NULL = chưa"),
                    LoiGanNhat = table.Column<string>(type: "nvarchar(500)", maxLength: 500, nullable: true, comment: "Lỗi gần nhất hoặc lý do bỏ qua"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_HangDoiThongBaoDay", x => x.Id);
                },
                comment: "Hàng đợi thông báo đẩy tin nhắn (ghi cùng giao dịch với tin nhắn, worker gửi FCM/APNs)");

            migrationBuilder.CreateIndex(
                name: "IX_HangDoiThongBaoDay_NgayCapNhat",
                table: "HangDoiThongBaoDay",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_HangDoiThongBaoDay_ThuLaiLuc",
                table: "HangDoiThongBaoDay",
                column: "ThuLaiLuc",
                filter: "[DaGuiLuc] IS NULL AND [BoCuocLuc] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_HangDoiThongBaoDay_TinNhanId_NguoiNhanId",
                table: "HangDoiThongBaoDay",
                columns: new[] { "TinNhanId", "NguoiNhanId" },
                unique: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "HangDoiThongBaoDay");
        }
    }
}
