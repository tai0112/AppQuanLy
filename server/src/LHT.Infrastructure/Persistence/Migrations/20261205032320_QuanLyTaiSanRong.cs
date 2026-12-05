using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class QuanLyTaiSanRong : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "DinhGiaTaiSan",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    TaiSanId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Tài sản / nghĩa vụ được định giá"),
                    GiaTri = table.Column<decimal>(type: "decimal(19,4)", precision: 19, scale: 4, nullable: false, comment: "Giá trị tại ngày áp dụng"),
                    NgayApDung = table.Column<DateOnly>(type: "date", nullable: false, comment: "Ngày áp dụng giá trị"),
                    GhiChu = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Ghi chú"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng sở hữu bản ghi")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_DinhGiaTaiSan", x => x.Id);
                    table.ForeignKey(
                        name: "FK_DinhGiaTaiSan_NguoiDung_NguoiDungId",
                        column: x => x.NguoiDungId,
                        principalTable: "NguoiDung",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Lịch sử định giá tài sản / nghĩa vụ khác (mỗi lần cập nhật là một bản ghi riêng)");

            migrationBuilder.CreateTable(
                name: "MocTaiSanRong",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    NgayMoc = table.Column<DateOnly>(type: "date", nullable: false, comment: "Ngày của mốc (ngày địa phương)"),
                    TienCoSo = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: false, comment: "Tiền cơ sở lúc ghi"),
                    TongTaiSan = table.Column<decimal>(type: "decimal(19,4)", precision: 19, scale: 4, nullable: false, comment: "Tổng tài sản"),
                    TongNo = table.Column<decimal>(type: "decimal(19,4)", precision: 19, scale: 4, nullable: false, comment: "Tổng nợ phải trả"),
                    TaiSanRong = table.Column<decimal>(type: "decimal(19,4)", precision: 19, scale: 4, nullable: false, comment: "Tài sản ròng = tài sản − nợ"),
                    ChiTietJson = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Tổng theo nhóm (JSON)"),
                    DayDuTyGia = table.Column<bool>(type: "bit", nullable: false, comment: "Đủ tỷ giá cho mọi khoản"),
                    TienThieuTyGia = table.Column<string>(type: "nvarchar(100)", maxLength: 100, nullable: true, comment: "Các loại tiền thiếu tỷ giá"),
                    PhienBanCongThuc = table.Column<int>(type: "int", nullable: false, comment: "Phiên bản công thức tính"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng sở hữu bản ghi")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_MocTaiSanRong", x => x.Id);
                    table.ForeignKey(
                        name: "FK_MocTaiSanRong_NguoiDung_NguoiDungId",
                        column: x => x.NguoiDungId,
                        principalTable: "NguoiDung",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Mốc tài sản ròng theo ngày (app ghi khi được mở) để vẽ lịch sử");

            migrationBuilder.CreateTable(
                name: "TaiSanKhac",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    PhanLoai = table.Column<byte>(type: "tinyint", nullable: false, comment: "1 = Tài sản, 2 = Nghĩa vụ (nợ)"),
                    Nhom = table.Column<byte>(type: "tinyint", nullable: false, comment: "Nhóm: tài sản 1 vàng, 2 xe, 3 bất động sản, 4 đầu tư, 5 tiền chưa theo dõi, 9 khác; nghĩa vụ 11 trả góp, 12 vay ngoài app, 19 khác"),
                    Ten = table.Column<string>(type: "nvarchar(200)", maxLength: 200, nullable: false, comment: "Tên tài sản / nghĩa vụ"),
                    MaTienTe = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: false, comment: "Mã tiền tệ"),
                    GiaTriBanDau = table.Column<decimal>(type: "decimal(19,4)", precision: 19, scale: 4, nullable: true, comment: "Giá trị ban đầu (dùng khi chưa có lần định giá nào)"),
                    TinhVaoTong = table.Column<bool>(type: "bit", nullable: false, defaultValue: true, comment: "Có tính vào tài sản ròng không"),
                    DaLuuTru = table.Column<bool>(type: "bit", nullable: false, comment: "Đã lưu trữ"),
                    BieuTuong = table.Column<string>(type: "nvarchar(50)", maxLength: 50, nullable: true, comment: "Biểu tượng"),
                    MauSac = table.Column<string>(type: "nvarchar(20)", maxLength: 20, nullable: true, comment: "Màu"),
                    ThuTu = table.Column<int>(type: "int", nullable: false, comment: "Thứ tự hiển thị"),
                    GhiChu = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Ghi chú"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng sở hữu bản ghi")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_TaiSanKhac", x => x.Id);
                    table.ForeignKey(
                        name: "FK_TaiSanKhac_NguoiDung_NguoiDungId",
                        column: x => x.NguoiDungId,
                        principalTable: "NguoiDung",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Tài sản / nghĩa vụ khác nhập tay cho tài sản ròng (vàng, xe, nhà, trả góp...)");

            migrationBuilder.CreateIndex(
                name: "IX_DinhGiaTaiSan_NguoiDungId_NgayCapNhat",
                table: "DinhGiaTaiSan",
                columns: new[] { "NguoiDungId", "NgayCapNhat" });

            migrationBuilder.CreateIndex(
                name: "IX_DinhGiaTaiSan_NguoiDungId_TaiSanId",
                table: "DinhGiaTaiSan",
                columns: new[] { "NguoiDungId", "TaiSanId" });

            migrationBuilder.CreateIndex(
                name: "IX_DinhGiaTaiSan_TaiSanId_NgayApDung",
                table: "DinhGiaTaiSan",
                columns: new[] { "TaiSanId", "NgayApDung" });

            migrationBuilder.CreateIndex(
                name: "IX_MocTaiSanRong_NguoiDungId_NgayCapNhat",
                table: "MocTaiSanRong",
                columns: new[] { "NguoiDungId", "NgayCapNhat" });

            migrationBuilder.CreateIndex(
                name: "IX_MocTaiSanRong_NguoiDungId_NgayMoc",
                table: "MocTaiSanRong",
                columns: new[] { "NguoiDungId", "NgayMoc" },
                unique: true,
                filter: "[NgayXoa] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_TaiSanKhac_NguoiDungId",
                table: "TaiSanKhac",
                column: "NguoiDungId");

            migrationBuilder.CreateIndex(
                name: "IX_TaiSanKhac_NguoiDungId_NgayCapNhat",
                table: "TaiSanKhac",
                columns: new[] { "NguoiDungId", "NgayCapNhat" });
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "DinhGiaTaiSan");

            migrationBuilder.DropTable(
                name: "MocTaiSanRong");

            migrationBuilder.DropTable(
                name: "TaiSanKhac");
        }
    }
}
