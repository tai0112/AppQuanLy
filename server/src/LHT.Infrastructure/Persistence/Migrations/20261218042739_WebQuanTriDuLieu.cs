using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class WebQuanTriDuLieu : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<int>(
                name: "PhienBan",
                table: "GiaoDich",
                type: "int",
                nullable: false,
                defaultValue: 0,
                comment: "Phiên bản sửa phía máy chủ (web cá nhân / quản trị). Máy chủ tự tăng; thiết bị gửi bản cũ hơn bị từ chối revision_conflict");

            migrationBuilder.CreateTable(
                name: "NhatKyTruyCapDuLieu",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    NguoiThucHienId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người thực hiện"),
                    ChuDuLieuId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Chủ dữ liệu"),
                    PhienTruyCapId = table.Column<Guid>(type: "uniqueidentifier", nullable: true, comment: "Phiên truy cập (NULL = chủ dữ liệu tự thao tác hoặc mở phiên thất bại)"),
                    ThaoTac = table.Column<string>(type: "nvarchar(40)", maxLength: 40, nullable: false, comment: "Hành động: open_access, close_access, view_summary, list_transactions, view_transaction, update_transaction, ..."),
                    LoaiDoiTuong = table.Column<string>(type: "nvarchar(40)", maxLength: 40, nullable: true, comment: "Loại đối tượng: transaction, finance"),
                    DoiTuongId = table.Column<Guid>(type: "uniqueidentifier", nullable: true, comment: "Đối tượng"),
                    LyDo = table.Column<string>(type: "nvarchar(500)", maxLength: 500, nullable: true, comment: "Mục đích / lý do"),
                    KetQua = table.Column<string>(type: "nvarchar(20)", maxLength: 20, nullable: false, comment: "Kết quả: ok, denied, conflict, invalid, not_found, disabled"),
                    TruocJson = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Giá trị trước (JSON giới hạn trường)"),
                    SauJson = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Giá trị sau (JSON giới hạn trường)"),
                    MaYeuCau = table.Column<string>(type: "nvarchar(100)", maxLength: 100, nullable: true, comment: "Mã yêu cầu (đối chiếu nhật ký máy chủ)"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_NhatKyTruyCapDuLieu", x => x.Id);
                },
                comment: "Nhật ký truy cập dữ liệu người dùng");

            migrationBuilder.CreateTable(
                name: "PhienTruyCapDuLieu",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    NguoiThucHienId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Quản trị viên thực hiện"),
                    ChuDuLieuId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Chủ dữ liệu"),
                    PhanHe = table.Column<string>(type: "nvarchar(40)", maxLength: 40, nullable: false, comment: "Phân hệ dữ liệu: finance"),
                    CheDo = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: false, comment: "Chế độ: view (chỉ xem) / edit (xem và sửa)"),
                    MucDich = table.Column<string>(type: "nvarchar(500)", maxLength: 500, nullable: false, comment: "Mục đích truy cập"),
                    HetHanLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Hết hạn lúc (UTC)"),
                    ThuHoiLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Đóng / thu hồi lúc (UTC)"),
                    DiaChiIp = table.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: true, comment: "Địa chỉ IP lúc mở phiên"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_PhienTruyCapDuLieu", x => x.Id);
                },
                comment: "Phiên truy cập dữ liệu người dùng của quản trị viên");

            migrationBuilder.CreateIndex(
                name: "IX_NhatKyTruyCapDuLieu_ChuDuLieuId_NgayTao",
                table: "NhatKyTruyCapDuLieu",
                columns: new[] { "ChuDuLieuId", "NgayTao" });

            migrationBuilder.CreateIndex(
                name: "IX_NhatKyTruyCapDuLieu_DoiTuongId",
                table: "NhatKyTruyCapDuLieu",
                column: "DoiTuongId");

            migrationBuilder.CreateIndex(
                name: "IX_NhatKyTruyCapDuLieu_NgayCapNhat",
                table: "NhatKyTruyCapDuLieu",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_NhatKyTruyCapDuLieu_NguoiThucHienId_NgayTao",
                table: "NhatKyTruyCapDuLieu",
                columns: new[] { "NguoiThucHienId", "NgayTao" });

            migrationBuilder.CreateIndex(
                name: "IX_PhienTruyCapDuLieu_NgayCapNhat",
                table: "PhienTruyCapDuLieu",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_PhienTruyCapDuLieu_NguoiThucHienId_ChuDuLieuId_HetHanLuc",
                table: "PhienTruyCapDuLieu",
                columns: new[] { "NguoiThucHienId", "ChuDuLieuId", "HetHanLuc" });
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "NhatKyTruyCapDuLieu");

            migrationBuilder.DropTable(
                name: "PhienTruyCapDuLieu");

            migrationBuilder.DropColumn(
                name: "PhienBan",
                table: "GiaoDich");
        }
    }
}
