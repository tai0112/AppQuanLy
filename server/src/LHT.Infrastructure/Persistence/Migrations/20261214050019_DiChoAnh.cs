using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class DiChoAnh : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<string>(
                name: "DuongDanAnhNguon",
                table: "DiChoSanPhamNguon",
                type: "nvarchar(1000)",
                maxLength: 1000,
                nullable: true,
                comment: "URL ảnh gốc đọc từ đúng mặt hàng (chỉ ghi khi nguồn bật tải ảnh)");

            migrationBuilder.AddColumn<bool>(
                name: "BatHienAnh",
                table: "DiChoNguon",
                type: "bit",
                nullable: false,
                defaultValue: false,
                comment: "Cho phép app hiện ảnh đã duyệt của nguồn (tách riêng với hiện giá)");

            migrationBuilder.AddColumn<bool>(
                name: "BatTaiAnh",
                table: "DiChoNguon",
                type: "bit",
                nullable: false,
                defaultValue: false,
                comment: "Cho phép worker tải ảnh sản phẩm của nguồn (mặc định tắt)");

            migrationBuilder.CreateTable(
                name: "DiChoAnh",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    SanPhamNguonId = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                    NguonId = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                    NguonChungCu = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: false, comment: "crawl = worker tải từ trang nguồn, upload = quản trị tải lên"),
                    DuongDanNguon = table.Column<string>(type: "nvarchar(1000)", maxLength: 1000, nullable: true, comment: "URL ảnh gốc đã tải (crawl)"),
                    TrangThai = table.Column<string>(type: "nvarchar(12)", maxLength: 12, nullable: false, comment: "queued, pending (chờ duyệt), approved, hidden, failed, revoked"),
                    PhienBan = table.Column<int>(type: "int", nullable: false, comment: "Tăng mỗi lần đổi nội dung → URL ảnh mới, bộ nhớ đệm cũ tự hết dùng"),
                    MaBam = table.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: true, comment: "SHA-256 của tệp WebP (khoá tới DiChoAnhTep)"),
                    Rong = table.Column<int>(type: "int", nullable: false),
                    Cao = table.Column<int>(type: "int", nullable: false),
                    DungLuong = table.Column<int>(type: "int", nullable: false),
                    MaLoi = table.Column<string>(type: "nvarchar(40)", maxLength: 40, nullable: true),
                    SoLanThu = table.Column<int>(type: "int", nullable: false),
                    TaiLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true),
                    ThuLaiLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true),
                    NguoiDuyetId = table.Column<Guid>(type: "uniqueidentifier", nullable: true),
                    DuyetLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_DiChoAnh", x => x.Id);
                    table.ForeignKey(
                        name: "FK_DiChoAnh_DiChoSanPhamNguon_SanPhamNguonId",
                        column: x => x.SanPhamNguonId,
                        principalTable: "DiChoSanPhamNguon",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Đi chợ: ảnh sản phẩm (tham chiếu tệp, nguồn, phiên bản, trạng thái duyệt)");

            migrationBuilder.CreateTable(
                name: "DiChoAnhTep",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    MaBam = table.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: false),
                    KieuNoiDung = table.Column<string>(type: "nvarchar(30)", maxLength: 30, nullable: false),
                    NoiDung = table.Column<byte[]>(type: "varbinary(max)", nullable: false),
                    Rong = table.Column<int>(type: "int", nullable: false),
                    Cao = table.Column<int>(type: "int", nullable: false),
                    DungLuong = table.Column<int>(type: "int", nullable: false),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_DiChoAnhTep", x => x.Id);
                },
                comment: "Đi chợ: tệp ảnh thu nhỏ WebP (khử trùng theo mã băm)");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoAnh_MaBam",
                table: "DiChoAnh",
                column: "MaBam");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoAnh_NgayCapNhat",
                table: "DiChoAnh",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoAnh_NguonId_TrangThai",
                table: "DiChoAnh",
                columns: new[] { "NguonId", "TrangThai" });

            migrationBuilder.CreateIndex(
                name: "IX_DiChoAnh_SanPhamNguonId",
                table: "DiChoAnh",
                column: "SanPhamNguonId",
                unique: true,
                filter: "[NgayXoa] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoAnhTep_MaBam",
                table: "DiChoAnhTep",
                column: "MaBam",
                unique: true,
                filter: "[NgayXoa] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoAnhTep_NgayCapNhat",
                table: "DiChoAnhTep",
                column: "NgayCapNhat");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "DiChoAnh");

            migrationBuilder.DropTable(
                name: "DiChoAnhTep");

            migrationBuilder.DropColumn(
                name: "DuongDanAnhNguon",
                table: "DiChoSanPhamNguon");

            migrationBuilder.DropColumn(
                name: "BatHienAnh",
                table: "DiChoNguon");

            migrationBuilder.DropColumn(
                name: "BatTaiAnh",
                table: "DiChoNguon");
        }
    }
}
