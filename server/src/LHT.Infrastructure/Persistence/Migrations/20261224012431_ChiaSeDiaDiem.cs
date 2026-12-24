using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class ChiaSeDiaDiem : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "ChiaSeDiaDiem",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    PhanLoai = table.Column<byte>(type: "tinyint", nullable: false, comment: "Loại: 1=ghim, 2=điểm hẹn, 3=bình chọn, 4=check-in bài viết, 5=địa điểm chung của nhóm"),
                    HoiThoaiId = table.Column<Guid>(type: "uniqueidentifier", nullable: true, comment: "Phòng chat (ghim / điểm hẹn / bình chọn / địa điểm chung)"),
                    BaiVietId = table.Column<Guid>(type: "uniqueidentifier", nullable: true, comment: "Bài viết (check-in)"),
                    TinNhanId = table.Column<Guid>(type: "uniqueidentifier", nullable: true, comment: "Tin nhắn mang địa điểm (ghim / điểm hẹn / bình chọn)"),
                    Ten = table.Column<string>(type: "nvarchar(150)", maxLength: 150, nullable: false, comment: "Tên địa điểm / tiêu đề điểm hẹn, bình chọn"),
                    DiaChi = table.Column<string>(type: "nvarchar(300)", maxLength: 300, nullable: true, comment: "Địa chỉ do người gửi nhập (tuỳ chọn)"),
                    ViDo = table.Column<double>(type: "float", nullable: true, comment: "Vĩ độ (đã làm tròn theo mức chính xác)"),
                    KinhDo = table.Column<double>(type: "float", nullable: true, comment: "Kinh độ (đã làm tròn theo mức chính xác)"),
                    DoChinhXac = table.Column<byte>(type: "tinyint", nullable: false, comment: "Mức chính xác: 1=chính xác, 2=gần đúng (~1 km)"),
                    GhiChu = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Ghi chú"),
                    HenLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời gian hẹn (UTC)"),
                    DongBinhChonLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm đóng bình chọn (NULL = đang mở)"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng sở hữu bản ghi")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_ChiaSeDiaDiem", x => x.Id);
                    table.ForeignKey(
                        name: "FK_ChiaSeDiaDiem_BaiViet_BaiVietId",
                        column: x => x.BaiVietId,
                        principalTable: "BaiViet",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_ChiaSeDiaDiem_HoiThoai_HoiThoaiId",
                        column: x => x.HoiThoaiId,
                        principalTable: "HoiThoai",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_ChiaSeDiaDiem_NguoiDung_NguoiDungId",
                        column: x => x.NguoiDungId,
                        principalTable: "NguoiDung",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_ChiaSeDiaDiem_TinNhan_TinNhanId",
                        column: x => x.TinNhanId,
                        principalTable: "TinNhan",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Địa điểm chia sẻ (ghim, điểm hẹn, bình chọn, check-in, địa điểm chung)");

            migrationBuilder.CreateTable(
                name: "LuaChonBinhChon",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    ChiaSeDiaDiemId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Bình chọn (ChiaSeDiaDiem)"),
                    NguoiDeXuatId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người đề xuất"),
                    Ten = table.Column<string>(type: "nvarchar(150)", maxLength: 150, nullable: false, comment: "Tên địa điểm"),
                    DiaChi = table.Column<string>(type: "nvarchar(300)", maxLength: 300, nullable: true, comment: "Địa chỉ (tuỳ chọn)"),
                    ViDo = table.Column<double>(type: "float", nullable: true, comment: "Vĩ độ (đã làm tròn)"),
                    KinhDo = table.Column<double>(type: "float", nullable: true, comment: "Kinh độ (đã làm tròn)"),
                    DoChinhXac = table.Column<byte>(type: "tinyint", nullable: false, comment: "Mức chính xác: 1=chính xác, 2=gần đúng"),
                    ThuTu = table.Column<int>(type: "int", nullable: false, comment: "Thứ tự hiển thị"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_LuaChonBinhChon", x => x.Id);
                    table.ForeignKey(
                        name: "FK_LuaChonBinhChon_ChiaSeDiaDiem_ChiaSeDiaDiemId",
                        column: x => x.ChiaSeDiaDiemId,
                        principalTable: "ChiaSeDiaDiem",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Lựa chọn của bình chọn địa điểm");

            migrationBuilder.CreateTable(
                name: "TraLoiDiemHen",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    ChiaSeDiaDiemId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Điểm hẹn (ChiaSeDiaDiem)"),
                    NguoiTraLoiId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người trả lời"),
                    TrangThai = table.Column<byte>(type: "tinyint", nullable: false, comment: "Trả lời: 1=đi, 2=không đi, 3=chưa chắc"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_TraLoiDiemHen", x => x.Id);
                    table.ForeignKey(
                        name: "FK_TraLoiDiemHen_ChiaSeDiaDiem_ChiaSeDiaDiemId",
                        column: x => x.ChiaSeDiaDiemId,
                        principalTable: "ChiaSeDiaDiem",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Trả lời điểm hẹn");

            migrationBuilder.CreateTable(
                name: "PhieuBinhChon",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    ChiaSeDiaDiemId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Bình chọn (ChiaSeDiaDiem)"),
                    LuaChonId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Lựa chọn đã bầu"),
                    NguoiBauId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người bầu"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_PhieuBinhChon", x => x.Id);
                    table.ForeignKey(
                        name: "FK_PhieuBinhChon_ChiaSeDiaDiem_ChiaSeDiaDiemId",
                        column: x => x.ChiaSeDiaDiemId,
                        principalTable: "ChiaSeDiaDiem",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_PhieuBinhChon_LuaChonBinhChon_LuaChonId",
                        column: x => x.LuaChonId,
                        principalTable: "LuaChonBinhChon",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Phiếu bình chọn địa điểm");

            migrationBuilder.CreateIndex(
                name: "IX_ChiaSeDiaDiem_BaiVietId",
                table: "ChiaSeDiaDiem",
                column: "BaiVietId",
                filter: "[BaiVietId] IS NOT NULL AND [NgayXoa] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_ChiaSeDiaDiem_HoiThoaiId_PhanLoai",
                table: "ChiaSeDiaDiem",
                columns: new[] { "HoiThoaiId", "PhanLoai" },
                filter: "[NgayXoa] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_ChiaSeDiaDiem_NguoiDungId_NgayCapNhat",
                table: "ChiaSeDiaDiem",
                columns: new[] { "NguoiDungId", "NgayCapNhat" });

            migrationBuilder.CreateIndex(
                name: "IX_ChiaSeDiaDiem_TinNhanId",
                table: "ChiaSeDiaDiem",
                column: "TinNhanId",
                filter: "[TinNhanId] IS NOT NULL");

            migrationBuilder.CreateIndex(
                name: "IX_LuaChonBinhChon_ChiaSeDiaDiemId_ThuTu",
                table: "LuaChonBinhChon",
                columns: new[] { "ChiaSeDiaDiemId", "ThuTu" });

            migrationBuilder.CreateIndex(
                name: "IX_LuaChonBinhChon_NgayCapNhat",
                table: "LuaChonBinhChon",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_PhieuBinhChon_ChiaSeDiaDiemId_NguoiBauId",
                table: "PhieuBinhChon",
                columns: new[] { "ChiaSeDiaDiemId", "NguoiBauId" },
                unique: true,
                filter: "[NgayXoa] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_PhieuBinhChon_LuaChonId",
                table: "PhieuBinhChon",
                column: "LuaChonId");

            migrationBuilder.CreateIndex(
                name: "IX_PhieuBinhChon_NgayCapNhat",
                table: "PhieuBinhChon",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_TraLoiDiemHen_ChiaSeDiaDiemId_NguoiTraLoiId",
                table: "TraLoiDiemHen",
                columns: new[] { "ChiaSeDiaDiemId", "NguoiTraLoiId" },
                unique: true,
                filter: "[NgayXoa] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_TraLoiDiemHen_NgayCapNhat",
                table: "TraLoiDiemHen",
                column: "NgayCapNhat");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "PhieuBinhChon");

            migrationBuilder.DropTable(
                name: "TraLoiDiemHen");

            migrationBuilder.DropTable(
                name: "LuaChonBinhChon");

            migrationBuilder.DropTable(
                name: "ChiaSeDiaDiem");
        }
    }
}
