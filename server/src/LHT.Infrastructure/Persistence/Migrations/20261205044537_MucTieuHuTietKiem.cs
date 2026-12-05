using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class MucTieuHuTietKiem : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<Guid>(
                name: "NghiepVuId",
                table: "LichSuHu",
                type: "uniqueidentifier",
                nullable: true,
                comment: "Nghiệp vụ liên kết (chi thực hiện mục tiêu): rút hũ + giao dịch chi cùng Id");

            migrationBuilder.AddColumn<bool>(
                name: "BatNhac",
                table: "HuTietKiem",
                type: "bit",
                nullable: false,
                defaultValue: false,
                comment: "Bật nhắc tiến độ / hạn");

            migrationBuilder.AddColumn<decimal>(
                name: "ChiPhiThucTe",
                table: "HuTietKiem",
                type: "decimal(19,4)",
                precision: 19,
                scale: 4,
                nullable: true,
                comment: "Chi phí thực tế khi hoàn thành");

            migrationBuilder.AddColumn<bool>(
                name: "CoKeHoachSuDung",
                table: "HuTietKiem",
                type: "bit",
                nullable: false,
                defaultValue: false,
                comment: "Có kế hoạch sử dụng tiền (mục tiêu mua sắm / chi)");

            migrationBuilder.AddColumn<Guid>(
                name: "DanhMucId",
                table: "HuTietKiem",
                type: "uniqueidentifier",
                nullable: true,
                comment: "Danh mục hũ (loại 5), null = chưa phân loại");

            migrationBuilder.AddColumn<string>(
                name: "DuongDanSanPham",
                table: "HuTietKiem",
                type: "nvarchar(1000)",
                maxLength: 1000,
                nullable: true,
                comment: "Link sản phẩm (http/https)");

            migrationBuilder.AddColumn<string>(
                name: "GhiChu",
                table: "HuTietKiem",
                type: "nvarchar(max)",
                nullable: true,
                comment: "Ghi chú");

            migrationBuilder.AddColumn<DateTimeOffset>(
                name: "HoanThanhLuc",
                table: "HuTietKiem",
                type: "datetimeoffset",
                nullable: true,
                comment: "Thời điểm xác nhận hoàn thành mục tiêu");

            migrationBuilder.AddColumn<byte>(
                name: "MucUuTien",
                table: "HuTietKiem",
                type: "tinyint",
                nullable: false,
                defaultValue: (byte)2,
                comment: "Ưu tiên: 1 thấp, 2 bình thường, 3 cao");

            migrationBuilder.AddColumn<Guid>(
                name: "NghiepVuHoanThanhId",
                table: "HuTietKiem",
                type: "uniqueidentifier",
                nullable: true,
                comment: "Nghiệp vụ chi thực hiện mục tiêu (liên kết lần rút hũ + giao dịch chi)");

            migrationBuilder.AddColumn<decimal>(
                name: "TichLuyDuKienThang",
                table: "HuTietKiem",
                type: "decimal(19,4)",
                precision: 19,
                scale: 4,
                nullable: true,
                comment: "Mức tích luỹ dự kiến mỗi tháng (chỉ là kế hoạch)");

            migrationBuilder.AddColumn<Guid>(
                name: "NghiepVuId",
                table: "GiaoDich",
                type: "uniqueidentifier",
                nullable: true,
                comment: "Nghiệp vụ liên kết (chi từ hũ): cùng Id với lần rút hũ tương ứng");

            migrationBuilder.CreateIndex(
                name: "IX_LichSuHu_NghiepVuId",
                table: "LichSuHu",
                column: "NghiepVuId");

            migrationBuilder.CreateIndex(
                name: "IX_HuTietKiem_DanhMucId",
                table: "HuTietKiem",
                column: "DanhMucId");

            migrationBuilder.CreateIndex(
                name: "IX_HuTietKiem_NghiepVuHoanThanhId",
                table: "HuTietKiem",
                column: "NghiepVuHoanThanhId");

            migrationBuilder.CreateIndex(
                name: "IX_GiaoDich_HuTietKiemId",
                table: "GiaoDich",
                column: "HuTietKiemId");

            migrationBuilder.CreateIndex(
                name: "IX_GiaoDich_NghiepVuId",
                table: "GiaoDich",
                column: "NghiepVuId");

            migrationBuilder.AddForeignKey(
                name: "FK_HuTietKiem_DanhMuc_DanhMucId",
                table: "HuTietKiem",
                column: "DanhMucId",
                principalTable: "DanhMuc",
                principalColumn: "Id",
                onDelete: ReferentialAction.Restrict);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropForeignKey(
                name: "FK_HuTietKiem_DanhMuc_DanhMucId",
                table: "HuTietKiem");

            migrationBuilder.DropIndex(
                name: "IX_LichSuHu_NghiepVuId",
                table: "LichSuHu");

            migrationBuilder.DropIndex(
                name: "IX_HuTietKiem_DanhMucId",
                table: "HuTietKiem");

            migrationBuilder.DropIndex(
                name: "IX_HuTietKiem_NghiepVuHoanThanhId",
                table: "HuTietKiem");

            migrationBuilder.DropIndex(
                name: "IX_GiaoDich_HuTietKiemId",
                table: "GiaoDich");

            migrationBuilder.DropIndex(
                name: "IX_GiaoDich_NghiepVuId",
                table: "GiaoDich");

            migrationBuilder.DropColumn(
                name: "NghiepVuId",
                table: "LichSuHu");

            migrationBuilder.DropColumn(
                name: "BatNhac",
                table: "HuTietKiem");

            migrationBuilder.DropColumn(
                name: "ChiPhiThucTe",
                table: "HuTietKiem");

            migrationBuilder.DropColumn(
                name: "CoKeHoachSuDung",
                table: "HuTietKiem");

            migrationBuilder.DropColumn(
                name: "DanhMucId",
                table: "HuTietKiem");

            migrationBuilder.DropColumn(
                name: "DuongDanSanPham",
                table: "HuTietKiem");

            migrationBuilder.DropColumn(
                name: "GhiChu",
                table: "HuTietKiem");

            migrationBuilder.DropColumn(
                name: "HoanThanhLuc",
                table: "HuTietKiem");

            migrationBuilder.DropColumn(
                name: "MucUuTien",
                table: "HuTietKiem");

            migrationBuilder.DropColumn(
                name: "NghiepVuHoanThanhId",
                table: "HuTietKiem");

            migrationBuilder.DropColumn(
                name: "TichLuyDuKienThang",
                table: "HuTietKiem");

            migrationBuilder.DropColumn(
                name: "NghiepVuId",
                table: "GiaoDich");
        }
    }
}
