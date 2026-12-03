using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class QuanLyCongNo : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "CongNo",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    PhanLoai = table.Column<byte>(type: "tinyint", nullable: false, comment: "Hướng nợ: 1 = Cho vay (phải thu), 2 = Đi vay (phải trả)"),
                    NguoiLienQuan = table.Column<string>(type: "nvarchar(200)", maxLength: 200, nullable: false, comment: "Tên người vay hoặc người cho vay"),
                    SoTien = table.Column<decimal>(type: "decimal(19,4)", precision: 19, scale: 4, nullable: false, comment: "Số tiền gốc"),
                    MaTienTe = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: false, comment: "Mã tiền tệ (VND, USD...)"),
                    TaiKhoanId = table.Column<Guid>(type: "uniqueidentifier", nullable: true, comment: "Tài khoản ảnh hưởng số dư khi giải ngân / nhận vay (NULL = chỉ theo dõi)"),
                    ThoiDiem = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm phát sinh khoản nợ"),
                    HanTra = table.Column<DateOnly>(type: "date", nullable: true, comment: "Ngày hẹn trả (tuỳ chọn)"),
                    GhiChu = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Ghi chú"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng sở hữu bản ghi")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_CongNo", x => x.Id);
                },
                comment: "Khoản công nợ (cho vay / đi vay)");

            migrationBuilder.CreateTable(
                name: "ThanhToanCongNo",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    CongNoId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoản công nợ"),
                    SoTien = table.Column<decimal>(type: "decimal(19,4)", precision: 19, scale: 4, nullable: false, comment: "Số tiền thu / trả"),
                    TaiKhoanId = table.Column<Guid>(type: "uniqueidentifier", nullable: true, comment: "Tài khoản nhận / trả tiền (NULL = không liên kết tài khoản)"),
                    ThoiDiem = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm thanh toán"),
                    GhiChu = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Ghi chú"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng sở hữu bản ghi")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_ThanhToanCongNo", x => x.Id);
                },
                comment: "Lịch sử thanh toán công nợ (thu nợ / trả nợ)");

            migrationBuilder.CreateIndex(
                name: "IX_CongNo_NguoiDungId_HanTra",
                table: "CongNo",
                columns: new[] { "NguoiDungId", "HanTra" });

            migrationBuilder.CreateIndex(
                name: "IX_CongNo_NguoiDungId_NgayCapNhat",
                table: "CongNo",
                columns: new[] { "NguoiDungId", "NgayCapNhat" });

            migrationBuilder.CreateIndex(
                name: "IX_CongNo_TaiKhoanId",
                table: "CongNo",
                column: "TaiKhoanId");

            migrationBuilder.CreateIndex(
                name: "IX_ThanhToanCongNo_CongNoId_ThoiDiem",
                table: "ThanhToanCongNo",
                columns: new[] { "CongNoId", "ThoiDiem" });

            migrationBuilder.CreateIndex(
                name: "IX_ThanhToanCongNo_NguoiDungId_NgayCapNhat",
                table: "ThanhToanCongNo",
                columns: new[] { "NguoiDungId", "NgayCapNhat" });

            migrationBuilder.CreateIndex(
                name: "IX_ThanhToanCongNo_TaiKhoanId",
                table: "ThanhToanCongNo",
                column: "TaiKhoanId");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "CongNo");

            migrationBuilder.DropTable(
                name: "ThanhToanCongNo");
        }
    }
}
