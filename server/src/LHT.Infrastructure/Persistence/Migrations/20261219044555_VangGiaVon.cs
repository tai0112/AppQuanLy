using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class VangGiaVon : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<string>(
                name: "CachNhapGiaVon",
                table: "TaiSanKhac",
                type: "nvarchar(10)",
                maxLength: 10,
                nullable: true,
                comment: "Cách nhập giá vốn: total = tổng hoá đơn, unit = đơn giá + phí");

            migrationBuilder.AddColumn<decimal>(
                name: "DonGiaMua",
                table: "TaiSanKhac",
                type: "decimal(19,4)",
                precision: 19,
                scale: 4,
                nullable: true,
                comment: "Đơn giá mua (khi nhập theo đơn giá)");

            migrationBuilder.AddColumn<string>(
                name: "DonViDonGiaMua",
                table: "TaiSanKhac",
                type: "nvarchar(10)",
                maxLength: 10,
                nullable: true,
                comment: "Đơn vị của đơn giá mua: luong / chi / g");

            migrationBuilder.AddColumn<string>(
                name: "DonViKhoiLuong",
                table: "TaiSanKhac",
                type: "nvarchar(10)",
                maxLength: 10,
                nullable: true,
                comment: "Đơn vị khối lượng: luong / chi / g");

            migrationBuilder.AddColumn<decimal>(
                name: "GiaVonTong",
                table: "TaiSanKhac",
                type: "decimal(19,4)",
                precision: 19,
                scale: 4,
                nullable: true,
                comment: "Giá vốn: tổng tiền thực trả cho lô (đã gồm phí), NULL = chưa có giá mua");

            migrationBuilder.AddColumn<decimal>(
                name: "KhoiLuongMua",
                table: "TaiSanKhac",
                type: "decimal(19,4)",
                precision: 19,
                scale: 4,
                nullable: true,
                comment: "Khối lượng đã mua của lô");

            migrationBuilder.AddColumn<DateOnly>(
                name: "NgayMua",
                table: "TaiSanKhac",
                type: "date",
                nullable: true,
                comment: "Ngày mua (nếu biết)");

            migrationBuilder.AddColumn<decimal>(
                name: "PhiMua",
                table: "TaiSanKhac",
                type: "decimal(19,4)",
                precision: 19,
                scale: 4,
                nullable: true,
                comment: "Tiền công / phí mua chưa nằm trong đơn giá");

            migrationBuilder.AddColumn<string>(
                name: "TienTeGiaVon",
                table: "TaiSanKhac",
                type: "nvarchar(10)",
                maxLength: 10,
                nullable: true,
                comment: "Mã tiền tệ của giá vốn");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "CachNhapGiaVon",
                table: "TaiSanKhac");

            migrationBuilder.DropColumn(
                name: "DonGiaMua",
                table: "TaiSanKhac");

            migrationBuilder.DropColumn(
                name: "DonViDonGiaMua",
                table: "TaiSanKhac");

            migrationBuilder.DropColumn(
                name: "DonViKhoiLuong",
                table: "TaiSanKhac");

            migrationBuilder.DropColumn(
                name: "GiaVonTong",
                table: "TaiSanKhac");

            migrationBuilder.DropColumn(
                name: "KhoiLuongMua",
                table: "TaiSanKhac");

            migrationBuilder.DropColumn(
                name: "NgayMua",
                table: "TaiSanKhac");

            migrationBuilder.DropColumn(
                name: "PhiMua",
                table: "TaiSanKhac");

            migrationBuilder.DropColumn(
                name: "TienTeGiaVon",
                table: "TaiSanKhac");
        }
    }
}
