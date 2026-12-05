using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class ThiTruongGia : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "ThiTruongMaGia",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    MaDinhDanh = table.Column<string>(type: "nvarchar(120)", maxLength: 120, nullable: false, comment: "Định danh ổn định dùng ở API, vd fx:vcb:USD (không đổi khi tên hiển thị đổi)"),
                    PhanLoai = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: false, comment: "Nhóm: fx, gold, fuel"),
                    MaNguon = table.Column<string>(type: "nvarchar(30)", maxLength: 30, nullable: false, comment: "Mã nguồn: vcb, erapi…"),
                    MaSanPham = table.Column<string>(type: "nvarchar(60)", maxLength: 60, nullable: false, comment: "Mã sản phẩm tại nguồn (USD, SJC_1L, RON95…)"),
                    Ten = table.Column<string>(type: "nvarchar(200)", maxLength: 200, nullable: false, comment: "Tên hiển thị"),
                    MaKhuVuc = table.Column<string>(type: "nvarchar(30)", maxLength: 30, nullable: true, comment: "Khu vực / vùng giá (nếu nguồn có)"),
                    TienYetGia = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: false, comment: "Đồng tiền của giá (VND)"),
                    DonVi = table.Column<string>(type: "nvarchar(20)", maxLength: 20, nullable: false, comment: "Đơn vị đã chuẩn hoá của giá: 1 USD, luong, chi, lit, kg"),
                    HeSoDonViGoc = table.Column<decimal>(type: "decimal(19,6)", precision: 19, scale: 6, nullable: false, comment: "Số đơn vị gốc nguồn niêm yết (vd 100 JPY) — giá lưu đã chia về 1 đơn vị"),
                    DangBat = table.Column<bool>(type: "bit", nullable: false, comment: "Còn được nguồn niêm yết"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_ThiTruongMaGia", x => x.Id);
                },
                comment: "Thị trường: mã giá công khai theo nguồn (ngoại tệ, vàng, nhiên liệu)");

            migrationBuilder.CreateTable(
                name: "ThiTruongNguon",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    MaNguon = table.Column<string>(type: "nvarchar(30)", maxLength: 30, nullable: false, comment: "Mã nguồn: vcb, erapi…"),
                    ThuLanCuoiLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Lần thử lấy gần nhất"),
                    ThanhCongLanCuoiLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Lần lấy thành công gần nhất"),
                    CongBoMoiNhatLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm công bố mới nhất của nguồn (nếu nguồn có)"),
                    TrangThai = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: false, comment: "ok, error"),
                    MaLoi = table.Column<string>(type: "nvarchar(40)", maxLength: 40, nullable: true, comment: "Mã lỗi đã làm sạch (không chứa nội dung trả về)"),
                    ThuLaiSau = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Không gọi lại nguồn trước thời điểm này (Retry-After / giãn cách khi lỗi)"),
                    SoLanLoiLienTiep = table.Column<int>(type: "int", nullable: false, comment: "Số lần lỗi liên tiếp"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_ThiTruongNguon", x => x.Id);
                },
                comment: "Thị trường: tình trạng từng nguồn giá");

            migrationBuilder.CreateTable(
                name: "ThiTruongLichSuGia",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    MaGiaId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Mã giá"),
                    LoaiGia = table.Column<string>(type: "nvarchar(20)", maxLength: 20, nullable: false, comment: "Loại giá: reference, buyCash, buyTransfer, buy, sell, retail"),
                    Gia = table.Column<decimal>(type: "decimal(28,12)", precision: 28, scale: 12, nullable: false, comment: "Giá cho 1 đơn vị chuẩn hoá (không làm tròn theo số chữ số hiển thị)"),
                    CongBoLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm nguồn công bố (NULL = nguồn không ghi giờ)"),
                    HieuLucLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm giá bắt đầu hiệu lực (NULL = ngay khi công bố)"),
                    QuanSatLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm máy chủ lấy được giá này lần đầu"),
                    PhienBanNguon = table.Column<string>(type: "nvarchar(60)", maxLength: 60, nullable: true, comment: "Phiên bản công bố của nguồn (vd mốc cập nhật)"),
                    DoTinCayThoiGian = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: false, comment: "Độ tin cậy thời gian: published (nguồn có giờ) hoặc observed (chỉ biết lúc lấy)"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_ThiTruongLichSuGia", x => x.Id);
                    table.ForeignKey(
                        name: "FK_ThiTruongLichSuGia_ThiTruongMaGia_MaGiaId",
                        column: x => x.MaGiaId,
                        principalTable: "ThiTruongMaGia",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Thị trường: lịch sử giá đã quan sát (chỉ thêm, không sửa)");

            migrationBuilder.CreateIndex(
                name: "IX_ThiTruongLichSuGia_MaGiaId_LoaiGia_QuanSatLuc",
                table: "ThiTruongLichSuGia",
                columns: new[] { "MaGiaId", "LoaiGia", "QuanSatLuc" },
                descending: new[] { false, false, true });

            migrationBuilder.CreateIndex(
                name: "IX_ThiTruongLichSuGia_NgayCapNhat",
                table: "ThiTruongLichSuGia",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_ThiTruongMaGia_MaDinhDanh",
                table: "ThiTruongMaGia",
                column: "MaDinhDanh",
                unique: true,
                filter: "[NgayXoa] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_ThiTruongMaGia_NgayCapNhat",
                table: "ThiTruongMaGia",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_ThiTruongNguon_MaNguon",
                table: "ThiTruongNguon",
                column: "MaNguon",
                unique: true,
                filter: "[NgayXoa] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_ThiTruongNguon_NgayCapNhat",
                table: "ThiTruongNguon",
                column: "NgayCapNhat");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "ThiTruongLichSuGia");

            migrationBuilder.DropTable(
                name: "ThiTruongNguon");

            migrationBuilder.DropTable(
                name: "ThiTruongMaGia");
        }
    }
}
