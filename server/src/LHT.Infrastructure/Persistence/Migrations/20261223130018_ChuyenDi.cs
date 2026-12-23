using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class ChuyenDi : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "ChuyenDi",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    Ten = table.Column<string>(type: "nvarchar(150)", maxLength: 150, nullable: false, comment: "Tên chuyến đi"),
                    NgayBatDau = table.Column<DateOnly>(type: "date", nullable: false, comment: "Ngày bắt đầu (theo giờ máy người dùng)"),
                    NgayKetThuc = table.Column<DateOnly>(type: "date", nullable: false, comment: "Ngày kết thúc (gồm cả ngày này)"),
                    NganSach = table.Column<decimal>(type: "decimal(19,4)", precision: 19, scale: 4, nullable: true, comment: "Ngân sách cả chuyến (NULL = không đặt)"),
                    NganSachNgay = table.Column<decimal>(type: "decimal(19,4)", precision: 19, scale: 4, nullable: true, comment: "Ngân sách mỗi ngày (NULL = chia đều ngân sách cả chuyến)"),
                    MaTienTe = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: false, defaultValue: "VND", comment: "Mã tiền tệ của ngân sách và tổng chuyến đi"),
                    GiaoDichIdsJson = table.Column<string>(type: "nvarchar(max)", nullable: false, defaultValue: "[]", comment: "ID giao dịch thuộc chuyến (JSON mảng GUID) — chỉ liên kết, không sao chép"),
                    BoGoiYIdsJson = table.Column<string>(type: "nvarchar(max)", nullable: false, defaultValue: "[]", comment: "ID giao dịch người dùng đã bỏ khỏi gợi ý (JSON mảng GUID)"),
                    DatTruocIdsJson = table.Column<string>(type: "nvarchar(max)", nullable: false, defaultValue: "[]", comment: "ID giao dịch đặt trước / mua online (JSON mảng GUID) — không tính là nơi đã đến"),
                    DaGheJson = table.Column<string>(type: "nvarchar(max)", nullable: false, defaultValue: "[]", comment: "Nơi người dùng tự đánh dấu đã ghé (JSON mảng: id, name, lat, lng, day)"),
                    VungGoiYJson = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Vùng dùng để gợi ý giao dịch (JSON hình vùng V3; NULL = không giới hạn vùng)"),
                    PhienBan = table.Column<int>(type: "int", nullable: false, defaultValue: 0, comment: "Phiên bản sửa: máy chủ tăng mỗi lần ghi; thiết bị gửi bản cũ hơn bị từ chối conflict"),
                    PhienBanDongBo = table.Column<byte[]>(type: "rowversion", nullable: false, comment: "Phiên bản đồng bộ (rowversion) - cursor pull theo thứ tự commit"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng sở hữu bản ghi")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_ChuyenDi", x => x.Id);
                    table.ForeignKey(
                        name: "FK_ChuyenDi_NguoiDung_NguoiDungId",
                        column: x => x.NguoiDungId,
                        principalTable: "NguoiDung",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Chuyến đi trên bản đồ chi tiêu (liên kết ID giao dịch, ngân sách, nơi người dùng đánh dấu đã ghé)");

            migrationBuilder.CreateIndex(
                name: "IX_ChuyenDi_NguoiDungId_NgayCapNhat",
                table: "ChuyenDi",
                columns: new[] { "NguoiDungId", "NgayCapNhat" });

            migrationBuilder.CreateIndex(
                name: "IX_ChuyenDi_NguoiDungId_PhienBanDongBo",
                table: "ChuyenDi",
                columns: new[] { "NguoiDungId", "PhienBanDongBo" });
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "ChuyenDi");
        }
    }
}
