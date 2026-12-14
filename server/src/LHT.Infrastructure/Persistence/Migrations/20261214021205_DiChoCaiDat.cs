using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class DiChoCaiDat : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "DiChoCaiDat",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    SoGioGiaCu = table.Column<double>(type: "float", nullable: false, comment: "Giá xác nhận cũ hơn số giờ này = giá tham khảo"),
                    PhanTramLechToiDa = table.Column<double>(type: "float", nullable: false, comment: "Giá mới lệch quá % này so với giá đã xác minh → chờ duyệt, giữ giá cũ"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_DiChoCaiDat", x => x.Id);
                },
                comment: "Đi chợ: cài đặt chung (một dòng, sửa trên app)");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoCaiDat_NgayCapNhat",
                table: "DiChoCaiDat",
                column: "NgayCapNhat");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "DiChoCaiDat");
        }
    }
}
