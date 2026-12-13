using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class DiChoQuanTriNguonV3 : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<string>(
                name: "KhaNangJson",
                table: "DiChoTienTrinh",
                type: "nvarchar(max)",
                nullable: true,
                comment: "Khả năng của worker (schema, bộ đọc, kiểu tìm trang) — API dùng để báo thiếu bộ đọc");

            migrationBuilder.AddColumn<int>(
                name: "HanGiaGio",
                table: "DiChoNguon",
                type: "int",
                nullable: true,
                comment: "Giá cũ hơn số giờ này không dùng cho giỏ (theo cấu hình đang chạy, NULL = mặc định hệ thống)");

            migrationBuilder.AddColumn<string>(
                name: "DauVaoJson",
                table: "DiChoLuotThuThap",
                type: "nvarchar(max)",
                nullable: true,
                comment: "Tham số lượt (URL mẫu khảo sát, số mẫu xem thử…) — không chứa bí mật");

            migrationBuilder.AddColumn<DateTimeOffset>(
                name: "YeuCauHuyLuc",
                table: "DiChoLuotThuThap",
                type: "datetimeoffset",
                nullable: true,
                comment: "Quản trị yêu cầu dừng: worker dừng trước yêu cầu mạng kế tiếp");

            migrationBuilder.CreateTable(
                name: "DiChoChinhSachMien",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    TenMien = table.Column<string>(type: "nvarchar(253)", maxLength: 253, nullable: false, comment: "Tên miền chính xác (chữ thường, không cổng)"),
                    TrangThai = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: false, comment: "pending, approved, revoked"),
                    PhamViDuongDan = table.Column<string>(type: "nvarchar(500)", maxLength: 500, nullable: true, comment: "Tiền tố đường dẫn được phép, phân tách dấu phẩy (NULL = toàn miền)"),
                    GianCachGiay = table.Column<int>(type: "int", nullable: false, comment: "Giãn cách tối thiểu giữa hai yêu cầu tới miền (giây, mọi worker)"),
                    SoYeuCauToiDaNgay = table.Column<int>(type: "int", nullable: false, comment: "Ngân sách yêu cầu mỗi ngày (giờ VN) cho toàn miền, gồm chạy thử, phân trang và thử lại"),
                    DuongDanDieuKhoan = table.Column<string>(type: "nvarchar(300)", maxLength: 300, nullable: true, comment: "URL điều kiện sử dụng đã đọc"),
                    CanCu = table.Column<string>(type: "nvarchar(1000)", maxLength: 1000, nullable: true, comment: "Căn cứ duyệt (robots, điều khoản, mục đích)"),
                    NguoiYeuCauId = table.Column<Guid>(type: "uniqueidentifier", nullable: true),
                    NguoiDuyetId = table.Column<Guid>(type: "uniqueidentifier", nullable: true),
                    DuyetLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true),
                    GhiChuDuyet = table.Column<string>(type: "nvarchar(300)", maxLength: 300, nullable: true, comment: "Lý do duyệt / thu hồi gần nhất"),
                    TaoTu = table.Column<string>(type: "nvarchar(12)", maxLength: 12, nullable: false, comment: "admin hoặc appsettings (chuyển một lần từ Grocery:ApprovedHosts)"),
                    NgayDem = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: true, comment: "Ngày đếm (yyyy-MM-dd giờ VN)"),
                    SoYeuCauTrongNgay = table.Column<int>(type: "int", nullable: false, comment: "Số yêu cầu đã cấp trong ngày"),
                    LuotTaiKeTiepLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm sớm nhất được gửi yêu cầu kế tiếp tới miền (UTC)"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_DiChoChinhSachMien", x => x.Id);
                },
                comment: "Đi chợ: chính sách tên miền được phép thu thập (duyệt / thu hồi, giới hạn tốc độ)");

            migrationBuilder.CreateTable(
                name: "DiChoMucLuot",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    LuotThuThapId = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                    ViTri = table.Column<int>(type: "int", nullable: false),
                    MucTieuId = table.Column<Guid>(type: "uniqueidentifier", nullable: true),
                    DuongDan = table.Column<string>(type: "nvarchar(1000)", maxLength: 1000, nullable: false),
                    TrangThai = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: false, comment: "pending, ok, failed, skipped"),
                    SoLanThu = table.Column<int>(type: "int", nullable: false),
                    MaLoi = table.Column<string>(type: "nvarchar(40)", maxLength: 40, nullable: true),
                    KetThucLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_DiChoMucLuot", x => x.Id);
                    table.ForeignKey(
                        name: "FK_DiChoMucLuot_DiChoLuotThuThap_LuotThuThapId",
                        column: x => x.LuotThuThapId,
                        principalTable: "DiChoLuotThuThap",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Đi chợ: mục cố định của một lượt cập nhật / khám phá");

            migrationBuilder.CreateTable(
                name: "DiChoMucTieu",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    NguonId = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                    PhamVi = table.Column<string>(type: "nvarchar(60)", maxLength: 60, nullable: false),
                    PhienBanCauHinh = table.Column<int>(type: "int", nullable: false),
                    LoaiMucTieu = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: false, comment: "product (trang chi tiết) hoặc page (trang danh sách đọc nhiều mặt hàng)"),
                    DuongDan = table.Column<string>(type: "nvarchar(1000)", maxLength: 1000, nullable: false, comment: "URL chuẩn hoá (https, bỏ tham số theo dõi, giữ biến thể / chi nhánh)"),
                    MaBamUrl = table.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: false, comment: "SHA-256 của URL chuẩn hoá"),
                    MaSku = table.Column<string>(type: "nvarchar(60)", maxLength: 60, nullable: true, comment: "Mã sản phẩm đọc được (để hợp nhất URL trùng)"),
                    TrangThai = table.Column<string>(type: "nvarchar(12)", maxLength: 12, nullable: false, comment: "active, duplicate, error"),
                    ThayLanDauLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false),
                    ThayLanCuoiLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false),
                    ThuLanCuoiLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true),
                    ThanhCongLanCuoiLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true),
                    DenHanLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Đến hạn cập nhật lúc (UTC)"),
                    SoLanLoi = table.Column<int>(type: "int", nullable: false),
                    MaLoiGanNhat = table.Column<string>(type: "nvarchar(40)", maxLength: 40, nullable: true),
                    Etag = table.Column<string>(type: "nvarchar(120)", maxLength: 120, nullable: true),
                    LastModified = table.Column<string>(type: "nvarchar(60)", maxLength: 60, nullable: true),
                    LaDuLieuThu = table.Column<bool>(type: "bit", nullable: false),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_DiChoMucTieu", x => x.Id);
                    table.ForeignKey(
                        name: "FK_DiChoMucTieu_DiChoNguon_NguonId",
                        column: x => x.NguonId,
                        principalTable: "DiChoNguon",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Đi chợ: mục tiêu thu thập (URL đã khám phá, lịch đến hạn)");

            migrationBuilder.CreateTable(
                name: "DiChoNhatKyQuanTri",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    NguoiThaoTacId = table.Column<Guid>(type: "uniqueidentifier", nullable: true),
                    HanhDong = table.Column<string>(type: "nvarchar(40)", maxLength: 40, nullable: false, comment: "source.create, version.activate, host.approve, host.revoke, job.cancel…"),
                    NguonId = table.Column<Guid>(type: "uniqueidentifier", nullable: true),
                    ChinhSachMienId = table.Column<Guid>(type: "uniqueidentifier", nullable: true),
                    PhienBanCauHinh = table.Column<int>(type: "int", nullable: true),
                    LyDo = table.Column<string>(type: "nvarchar(300)", maxLength: 300, nullable: true),
                    ChiTietJson = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Thay đổi chính (JSON ngắn)"),
                    ThoiDiem = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_DiChoNhatKyQuanTri", x => x.Id);
                },
                comment: "Đi chợ: nhật ký thao tác quản trị");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoChinhSachMien_NgayCapNhat",
                table: "DiChoChinhSachMien",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoChinhSachMien_TenMien",
                table: "DiChoChinhSachMien",
                column: "TenMien",
                unique: true,
                filter: "[NgayXoa] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoMucLuot_LuotThuThapId_ViTri",
                table: "DiChoMucLuot",
                columns: new[] { "LuotThuThapId", "ViTri" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_DiChoMucLuot_NgayCapNhat",
                table: "DiChoMucLuot",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoMucLuot_NgayTao",
                table: "DiChoMucLuot",
                column: "NgayTao");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoMucTieu_NgayCapNhat",
                table: "DiChoMucTieu",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoMucTieu_NguonId_PhamVi_PhienBanCauHinh_MaBamUrl",
                table: "DiChoMucTieu",
                columns: new[] { "NguonId", "PhamVi", "PhienBanCauHinh", "MaBamUrl" },
                unique: true,
                filter: "[NgayXoa] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoMucTieu_NguonId_PhamVi_PhienBanCauHinh_TrangThai_DenHanLuc",
                table: "DiChoMucTieu",
                columns: new[] { "NguonId", "PhamVi", "PhienBanCauHinh", "TrangThai", "DenHanLuc" });

            migrationBuilder.CreateIndex(
                name: "IX_DiChoNhatKyQuanTri_NgayCapNhat",
                table: "DiChoNhatKyQuanTri",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoNhatKyQuanTri_NguonId_ThoiDiem",
                table: "DiChoNhatKyQuanTri",
                columns: new[] { "NguonId", "ThoiDiem" },
                descending: new[] { false, true });

            migrationBuilder.CreateIndex(
                name: "IX_DiChoNhatKyQuanTri_ThoiDiem",
                table: "DiChoNhatKyQuanTri",
                column: "ThoiDiem");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "DiChoChinhSachMien");

            migrationBuilder.DropTable(
                name: "DiChoMucLuot");

            migrationBuilder.DropTable(
                name: "DiChoMucTieu");

            migrationBuilder.DropTable(
                name: "DiChoNhatKyQuanTri");

            migrationBuilder.DropColumn(
                name: "KhaNangJson",
                table: "DiChoTienTrinh");

            migrationBuilder.DropColumn(
                name: "HanGiaGio",
                table: "DiChoNguon");

            migrationBuilder.DropColumn(
                name: "DauVaoJson",
                table: "DiChoLuotThuThap");

            migrationBuilder.DropColumn(
                name: "YeuCauHuyLuc",
                table: "DiChoLuotThuThap");
        }
    }
}
