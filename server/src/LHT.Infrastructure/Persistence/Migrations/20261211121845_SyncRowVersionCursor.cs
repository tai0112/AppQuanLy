using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class SyncRowVersionCursor : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "TyGia",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "TienTe",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "ThanhToanCongNo",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "TangNhaThue",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "TaiSanKhac",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "TaiKhoan",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "PhieuThuTien",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "PhanBoThuChi",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "PhamViThue",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "NhatKyChuKy",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "NhacNho",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "NhaChoThue",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "NguoiThue",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "NguoiThamGiaLichTrinh",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "MocTaiSanRong",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "MauPhiDichVu",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "LichTrinhChiTiet",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "LichTrinh",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "LichSuHu",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "KyThuTien",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "KyKinh",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "KeHoach",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "HuTietKiem",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "HoaDonDien",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "HoaDonDichVu",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "GiaoDichDinhKy",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "GiaoDich",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "DinhMuc",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "DinhGiaTaiSan",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "DemNgayYeu",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "DanhMuc",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "CongToNhaThue",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "CongTo",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "CongNo",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "ChiSoCongToThue",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "CauHinhChuKy",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "CaiDat",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "BangGiaDien",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "BacGiaDien",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "AnhLichTrinh",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.AddColumn<byte[]>(
                name: "PhienBanDongBo",
                table: "AnhDinhKem",
                type: "rowversion",
                nullable: false,
                defaultValue: new byte[0],
                comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit");

            migrationBuilder.CreateIndex(
                name: "IX_TyGia_NguoiDungId_PhienBanDongBo",
                table: "TyGia",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_TienTe_NguoiDungId_PhienBanDongBo",
                table: "TienTe",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_ThanhToanCongNo_NguoiDungId_PhienBanDongBo",
                table: "ThanhToanCongNo",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_TangNhaThue_NguoiDungId_PhienBanDongBo",
                table: "TangNhaThue",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_TaiSanKhac_NguoiDungId_PhienBanDongBo",
                table: "TaiSanKhac",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_TaiKhoan_NguoiDungId_PhienBanDongBo",
                table: "TaiKhoan",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_PhieuThuTien_NguoiDungId_PhienBanDongBo",
                table: "PhieuThuTien",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_PhanBoThuChi_NguoiDungId_PhienBanDongBo",
                table: "PhanBoThuChi",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_PhamViThue_NguoiDungId_PhienBanDongBo",
                table: "PhamViThue",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_NhatKyChuKy_NguoiDungId_PhienBanDongBo",
                table: "NhatKyChuKy",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_NhacNho_NguoiDungId_PhienBanDongBo",
                table: "NhacNho",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_NhaChoThue_NguoiDungId_PhienBanDongBo",
                table: "NhaChoThue",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_NguoiThue_NguoiDungId_PhienBanDongBo",
                table: "NguoiThue",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_NguoiThamGiaLichTrinh_PhienBanDongBo",
                table: "NguoiThamGiaLichTrinh",
                column: "PhienBanDongBo");

            migrationBuilder.CreateIndex(
                name: "IX_MocTaiSanRong_NguoiDungId_PhienBanDongBo",
                table: "MocTaiSanRong",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_MauPhiDichVu_NguoiDungId_PhienBanDongBo",
                table: "MauPhiDichVu",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_LichTrinhChiTiet_PhienBanDongBo",
                table: "LichTrinhChiTiet",
                column: "PhienBanDongBo");

            migrationBuilder.CreateIndex(
                name: "IX_LichTrinh_NguoiDungId_PhienBanDongBo",
                table: "LichTrinh",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_LichSuHu_NguoiDungId_PhienBanDongBo",
                table: "LichSuHu",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_KyThuTien_NguoiDungId_PhienBanDongBo",
                table: "KyThuTien",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_KyKinh_NguoiDungId_PhienBanDongBo",
                table: "KyKinh",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_KeHoach_NguoiDungId_PhienBanDongBo",
                table: "KeHoach",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_HuTietKiem_NguoiDungId_PhienBanDongBo",
                table: "HuTietKiem",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_HoaDonDien_NguoiDungId_PhienBanDongBo",
                table: "HoaDonDien",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_HoaDonDichVu_NguoiDungId_PhienBanDongBo",
                table: "HoaDonDichVu",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_GiaoDichDinhKy_NguoiDungId_PhienBanDongBo",
                table: "GiaoDichDinhKy",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_GiaoDich_NguoiDungId_PhienBanDongBo",
                table: "GiaoDich",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_DinhMuc_NguoiDungId_PhienBanDongBo",
                table: "DinhMuc",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_DinhGiaTaiSan_NguoiDungId_PhienBanDongBo",
                table: "DinhGiaTaiSan",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_DemNgayYeu_NguoiDungId_PhienBanDongBo",
                table: "DemNgayYeu",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_DanhMuc_NguoiDungId_PhienBanDongBo",
                table: "DanhMuc",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_CongToNhaThue_NguoiDungId_PhienBanDongBo",
                table: "CongToNhaThue",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_CongTo_NguoiDungId_PhienBanDongBo",
                table: "CongTo",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_CongNo_NguoiDungId_PhienBanDongBo",
                table: "CongNo",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_ChiSoCongToThue_NguoiDungId_PhienBanDongBo",
                table: "ChiSoCongToThue",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_CauHinhChuKy_NguoiDungId_PhienBanDongBo",
                table: "CauHinhChuKy",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_CaiDat_NguoiDungId_PhienBanDongBo",
                table: "CaiDat",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_BangGiaDien_NguoiDungId_PhienBanDongBo",
                table: "BangGiaDien",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_BacGiaDien_NguoiDungId_PhienBanDongBo",
                table: "BacGiaDien",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });

            migrationBuilder.CreateIndex(
                name: "IX_AnhLichTrinh_PhienBanDongBo",
                table: "AnhLichTrinh",
                column: "PhienBanDongBo");

            migrationBuilder.CreateIndex(
                name: "IX_AnhDinhKem_NguoiDungId_PhienBanDongBo",
                table: "AnhDinhKem",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropIndex(
                name: "IX_TyGia_NguoiDungId_PhienBanDongBo",
                table: "TyGia");

            migrationBuilder.DropIndex(
                name: "IX_TienTe_NguoiDungId_PhienBanDongBo",
                table: "TienTe");

            migrationBuilder.DropIndex(
                name: "IX_ThanhToanCongNo_NguoiDungId_PhienBanDongBo",
                table: "ThanhToanCongNo");

            migrationBuilder.DropIndex(
                name: "IX_TangNhaThue_NguoiDungId_PhienBanDongBo",
                table: "TangNhaThue");

            migrationBuilder.DropIndex(
                name: "IX_TaiSanKhac_NguoiDungId_PhienBanDongBo",
                table: "TaiSanKhac");

            migrationBuilder.DropIndex(
                name: "IX_TaiKhoan_NguoiDungId_PhienBanDongBo",
                table: "TaiKhoan");

            migrationBuilder.DropIndex(
                name: "IX_PhieuThuTien_NguoiDungId_PhienBanDongBo",
                table: "PhieuThuTien");

            migrationBuilder.DropIndex(
                name: "IX_PhanBoThuChi_NguoiDungId_PhienBanDongBo",
                table: "PhanBoThuChi");

            migrationBuilder.DropIndex(
                name: "IX_PhamViThue_NguoiDungId_PhienBanDongBo",
                table: "PhamViThue");

            migrationBuilder.DropIndex(
                name: "IX_NhatKyChuKy_NguoiDungId_PhienBanDongBo",
                table: "NhatKyChuKy");

            migrationBuilder.DropIndex(
                name: "IX_NhacNho_NguoiDungId_PhienBanDongBo",
                table: "NhacNho");

            migrationBuilder.DropIndex(
                name: "IX_NhaChoThue_NguoiDungId_PhienBanDongBo",
                table: "NhaChoThue");

            migrationBuilder.DropIndex(
                name: "IX_NguoiThue_NguoiDungId_PhienBanDongBo",
                table: "NguoiThue");

            migrationBuilder.DropIndex(
                name: "IX_NguoiThamGiaLichTrinh_PhienBanDongBo",
                table: "NguoiThamGiaLichTrinh");

            migrationBuilder.DropIndex(
                name: "IX_MocTaiSanRong_NguoiDungId_PhienBanDongBo",
                table: "MocTaiSanRong");

            migrationBuilder.DropIndex(
                name: "IX_MauPhiDichVu_NguoiDungId_PhienBanDongBo",
                table: "MauPhiDichVu");

            migrationBuilder.DropIndex(
                name: "IX_LichTrinhChiTiet_PhienBanDongBo",
                table: "LichTrinhChiTiet");

            migrationBuilder.DropIndex(
                name: "IX_LichTrinh_NguoiDungId_PhienBanDongBo",
                table: "LichTrinh");

            migrationBuilder.DropIndex(
                name: "IX_LichSuHu_NguoiDungId_PhienBanDongBo",
                table: "LichSuHu");

            migrationBuilder.DropIndex(
                name: "IX_KyThuTien_NguoiDungId_PhienBanDongBo",
                table: "KyThuTien");

            migrationBuilder.DropIndex(
                name: "IX_KyKinh_NguoiDungId_PhienBanDongBo",
                table: "KyKinh");

            migrationBuilder.DropIndex(
                name: "IX_KeHoach_NguoiDungId_PhienBanDongBo",
                table: "KeHoach");

            migrationBuilder.DropIndex(
                name: "IX_HuTietKiem_NguoiDungId_PhienBanDongBo",
                table: "HuTietKiem");

            migrationBuilder.DropIndex(
                name: "IX_HoaDonDien_NguoiDungId_PhienBanDongBo",
                table: "HoaDonDien");

            migrationBuilder.DropIndex(
                name: "IX_HoaDonDichVu_NguoiDungId_PhienBanDongBo",
                table: "HoaDonDichVu");

            migrationBuilder.DropIndex(
                name: "IX_GiaoDichDinhKy_NguoiDungId_PhienBanDongBo",
                table: "GiaoDichDinhKy");

            migrationBuilder.DropIndex(
                name: "IX_GiaoDich_NguoiDungId_PhienBanDongBo",
                table: "GiaoDich");

            migrationBuilder.DropIndex(
                name: "IX_DinhMuc_NguoiDungId_PhienBanDongBo",
                table: "DinhMuc");

            migrationBuilder.DropIndex(
                name: "IX_DinhGiaTaiSan_NguoiDungId_PhienBanDongBo",
                table: "DinhGiaTaiSan");

            migrationBuilder.DropIndex(
                name: "IX_DemNgayYeu_NguoiDungId_PhienBanDongBo",
                table: "DemNgayYeu");

            migrationBuilder.DropIndex(
                name: "IX_DanhMuc_NguoiDungId_PhienBanDongBo",
                table: "DanhMuc");

            migrationBuilder.DropIndex(
                name: "IX_CongToNhaThue_NguoiDungId_PhienBanDongBo",
                table: "CongToNhaThue");

            migrationBuilder.DropIndex(
                name: "IX_CongTo_NguoiDungId_PhienBanDongBo",
                table: "CongTo");

            migrationBuilder.DropIndex(
                name: "IX_CongNo_NguoiDungId_PhienBanDongBo",
                table: "CongNo");

            migrationBuilder.DropIndex(
                name: "IX_ChiSoCongToThue_NguoiDungId_PhienBanDongBo",
                table: "ChiSoCongToThue");

            migrationBuilder.DropIndex(
                name: "IX_CauHinhChuKy_NguoiDungId_PhienBanDongBo",
                table: "CauHinhChuKy");

            migrationBuilder.DropIndex(
                name: "IX_CaiDat_NguoiDungId_PhienBanDongBo",
                table: "CaiDat");

            migrationBuilder.DropIndex(
                name: "IX_BangGiaDien_NguoiDungId_PhienBanDongBo",
                table: "BangGiaDien");

            migrationBuilder.DropIndex(
                name: "IX_BacGiaDien_NguoiDungId_PhienBanDongBo",
                table: "BacGiaDien");

            migrationBuilder.DropIndex(
                name: "IX_AnhLichTrinh_PhienBanDongBo",
                table: "AnhLichTrinh");

            migrationBuilder.DropIndex(
                name: "IX_AnhDinhKem_NguoiDungId_PhienBanDongBo",
                table: "AnhDinhKem");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "TyGia");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "TienTe");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "ThanhToanCongNo");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "TangNhaThue");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "TaiSanKhac");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "TaiKhoan");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "PhieuThuTien");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "PhanBoThuChi");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "PhamViThue");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "NhatKyChuKy");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "NhacNho");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "NhaChoThue");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "NguoiThue");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "NguoiThamGiaLichTrinh");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "MocTaiSanRong");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "MauPhiDichVu");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "LichTrinhChiTiet");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "LichTrinh");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "LichSuHu");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "KyThuTien");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "KyKinh");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "KeHoach");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "HuTietKiem");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "HoaDonDien");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "HoaDonDichVu");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "GiaoDichDinhKy");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "GiaoDich");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "DinhMuc");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "DinhGiaTaiSan");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "DemNgayYeu");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "DanhMuc");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "CongToNhaThue");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "CongTo");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "CongNo");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "ChiSoCongToThue");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "CauHinhChuKy");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "CaiDat");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "BangGiaDien");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "BacGiaDien");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "AnhLichTrinh");

            migrationBuilder.DropColumn(
                name: "PhienBanDongBo",
                table: "AnhDinhKem");
        }
    }
}
