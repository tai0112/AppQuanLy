using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class NoiQuen : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "NoiQuen",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    Ten = table.Column<string>(type: "nvarchar(150)", maxLength: 150, nullable: false, comment: "Tên nơi quen"),
                    ViDo = table.Column<double>(type: "float", nullable: true, comment: "Vĩ độ (NULL = chỉ có tên)"),
                    KinhDo = table.Column<double>(type: "float", nullable: true, comment: "Kinh độ (NULL = chỉ có tên)"),
                    BanKinhMet = table.Column<int>(type: "int", nullable: false, defaultValue: 50, comment: "Bán kính nhận diện (mét), 20–300"),
                    BieuTuong = table.Column<string>(type: "nvarchar(50)", maxLength: 50, nullable: false, defaultValue: "place", comment: "Tên biểu tượng"),
                    MauSac = table.Column<long>(type: "bigint", nullable: true, comment: "Màu ARGB (NULL = màu giao diện)"),
                    DanhMucId = table.Column<Guid>(type: "uniqueidentifier", nullable: true, comment: "Danh mục mặc định khi ghi tại đây"),
                    TenNhayCam = table.Column<bool>(type: "bit", nullable: false, comment: "Tên nhạy cảm: ẩn tên khi bật chế độ riêng tư"),
                    YeuThich = table.Column<bool>(type: "bit", nullable: false, comment: "Đánh dấu yêu thích"),
                    TenKhacJson = table.Column<string>(type: "nvarchar(max)", nullable: false, defaultValue: "[]", comment: "Tên cũ / bí danh (JSON mảng chuỗi) để khớp lịch sử giao dịch"),
                    MauGhiNhanhJson = table.Column<string>(type: "nvarchar(max)", nullable: false, defaultValue: "[]", comment: "Mẫu ghi nhanh (JSON mảng, tối đa 3: id, amount, currencyCode, categoryId, label)"),
                    PhienBan = table.Column<int>(type: "int", nullable: false, defaultValue: 0, comment: "Phiên bản sửa: máy chủ tăng mỗi lần ghi; thiết bị gửi bản cũ hơn bị từ chối conflict"),
                    PhienBanDongBo = table.Column<byte[]>(type: "rowversion", nullable: false, comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng sở hữu bản ghi")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_NoiQuen", x => x.Id);
                    table.ForeignKey(
                        name: "FK_NoiQuen_NguoiDung_NguoiDungId",
                        column: x => x.NguoiDungId,
                        principalTable: "NguoiDung",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Nơi quen trên bản đồ chi tiêu (địa điểm người dùng xác nhận + mẫu ghi nhanh)");

            migrationBuilder.CreateIndex(
                name: "IX_NoiQuen_NguoiDungId_NgayCapNhat",
                table: "NoiQuen",
                columns: new[] { "NguoiDungId", "NgayCapNhat" });

            migrationBuilder.CreateIndex(
                name: "IX_NoiQuen_NguoiDungId_PhienBanDongBo",
                table: "NoiQuen",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "NoiQuen");
        }
    }
}
