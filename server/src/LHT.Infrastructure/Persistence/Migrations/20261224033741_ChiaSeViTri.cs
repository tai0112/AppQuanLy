using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class ChiaSeViTri : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "ChiaSeViTri",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    LoaiNguoiNhan = table.Column<byte>(type: "tinyint", nullable: false, comment: "Người nhận: 1=cả phòng chat, 2=bạn bè chọn riêng"),
                    HoiThoaiId = table.Column<Guid>(type: "uniqueidentifier", nullable: true, comment: "Phòng chat nhận (khi người nhận là phòng)"),
                    DoChinhXac = table.Column<byte>(type: "tinyint", nullable: false, comment: "Mức chính xác: 1=chính xác, 2=gần đúng (~1 km)"),
                    SoPhut = table.Column<int>(type: "int", nullable: false, comment: "Thời hạn đã chọn (phút)"),
                    CapNhatNen = table.Column<bool>(type: "bit", nullable: false, comment: "Người dùng cho phép tiếp tục cập nhật khi thoát app"),
                    HetHanLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Hạn cuối (UTC) — sau thời điểm này mọi cập nhật bị từ chối"),
                    DungLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm dừng (UTC), NULL = còn chạy tới hạn"),
                    LyDoDung = table.Column<byte>(type: "tinyint", nullable: true, comment: "Lý do dừng: 1=bấm dừng, 2=hết hạn, 3=thay phiên mới, 4=rời phòng, 5=đăng xuất, 6=xoá tài khoản, 7=máy chủ tắt"),
                    ViDo = table.Column<double>(type: "float", nullable: true, comment: "Vĩ độ điểm mới nhất (đã làm tròn theo mức chính xác); xoá khi dừng"),
                    KinhDo = table.Column<double>(type: "float", nullable: true, comment: "Kinh độ điểm mới nhất (đã làm tròn theo mức chính xác); xoá khi dừng"),
                    SaiSoMet = table.Column<double>(type: "float", nullable: true, comment: "Sai số của điểm mới nhất (mét)"),
                    DiemLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm đo điểm mới nhất (UTC, theo đồng hồ máy chủ)"),
                    SoThuTuDiem = table.Column<long>(type: "bigint", nullable: false, comment: "Số thứ tự điểm mới nhất do app đánh (bỏ gói cũ / sai thứ tự)"),
                    TamDungLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm app báo tạm dừng (UTC), NULL = đang cập nhật"),
                    LyDoTamDung = table.Column<byte>(type: "tinyint", nullable: true, comment: "Lý do tạm dừng: 1=thoát app, 2=tắt GPS, 3=bị từ chối quyền, 4=mất tín hiệu"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng sở hữu bản ghi")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_ChiaSeViTri", x => x.Id);
                    table.ForeignKey(
                        name: "FK_ChiaSeViTri_HoiThoai_HoiThoaiId",
                        column: x => x.HoiThoaiId,
                        principalTable: "HoiThoai",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_ChiaSeViTri_NguoiDung_NguoiDungId",
                        column: x => x.NguoiDungId,
                        principalTable: "NguoiDung",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Phiên chia sẻ vị trí trực tiếp có thời hạn (chỉ giữ điểm mới nhất, không lưu đường đi)");

            migrationBuilder.CreateTable(
                name: "NguoiNhanChiaSeViTri",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    ChiaSeViTriId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Phiên chia sẻ (ChiaSeViTri)"),
                    NguoiNhanId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người nhận"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_NguoiNhanChiaSeViTri", x => x.Id);
                    table.ForeignKey(
                        name: "FK_NguoiNhanChiaSeViTri_ChiaSeViTri_ChiaSeViTriId",
                        column: x => x.ChiaSeViTriId,
                        principalTable: "ChiaSeViTri",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Người nhận của phiên chia sẻ vị trí trực tiếp (khi chọn bạn bè)");

            migrationBuilder.CreateIndex(
                name: "IX_ChiaSeViTri_HetHanLuc",
                table: "ChiaSeViTri",
                column: "HetHanLuc",
                filter: "[DungLuc] IS NULL AND [NgayXoa] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_ChiaSeViTri_HoiThoaiId_DungLuc",
                table: "ChiaSeViTri",
                columns: new[] { "HoiThoaiId", "DungLuc" },
                filter: "[HoiThoaiId] IS NOT NULL AND [NgayXoa] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_ChiaSeViTri_NguoiDungId_DungLuc",
                table: "ChiaSeViTri",
                columns: new[] { "NguoiDungId", "DungLuc" },
                filter: "[NgayXoa] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_ChiaSeViTri_NguoiDungId_NgayCapNhat",
                table: "ChiaSeViTri",
                columns: new[] { "NguoiDungId", "NgayCapNhat" });

            migrationBuilder.CreateIndex(
                name: "IX_NguoiNhanChiaSeViTri_ChiaSeViTriId_NguoiNhanId",
                table: "NguoiNhanChiaSeViTri",
                columns: new[] { "ChiaSeViTriId", "NguoiNhanId" },
                unique: true,
                filter: "[NgayXoa] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_NguoiNhanChiaSeViTri_NgayCapNhat",
                table: "NguoiNhanChiaSeViTri",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_NguoiNhanChiaSeViTri_NguoiNhanId",
                table: "NguoiNhanChiaSeViTri",
                column: "NguoiNhanId",
                filter: "[NgayXoa] IS NULL");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "NguoiNhanChiaSeViTri");

            migrationBuilder.DropTable(
                name: "ChiaSeViTri");
        }
    }
}
