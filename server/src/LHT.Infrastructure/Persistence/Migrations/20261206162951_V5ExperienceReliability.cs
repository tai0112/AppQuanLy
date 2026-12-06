using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class V5ExperienceReliability : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<bool>(
                name: "LaChuyenTiep",
                table: "TinNhan",
                type: "bit",
                nullable: false,
                defaultValue: false,
                comment: "Tin được chuyển tiếp từ tin khác (không lưu nguồn để không lộ danh tính)");

            migrationBuilder.AddColumn<DateTimeOffset>(
                name: "ThuHoiTinLuc",
                table: "TinNhan",
                type: "datetimeoffset",
                nullable: true,
                comment: "Thời điểm người gửi thu hồi (NULL = chưa thu hồi). Đã thu hồi thì nội dung bị xoá, chỉ còn dấu vết");

            migrationBuilder.AddColumn<int>(
                name: "SoNgayKetThucSau",
                table: "LichTrinhChiTiet",
                type: "int",
                nullable: false,
                defaultValue: 0,
                comment: "Số ngày giờ kết thúc lệch so với ngày của hoạt động: 0 = cùng ngày, 1 = hôm sau (hoạt động qua đêm)");

            migrationBuilder.AlterColumn<byte>(
                name: "LoaiDoiTuong",
                table: "CamXuc",
                type: "tinyint",
                nullable: false,
                comment: "Đối tượng: 1=bài viết, 2=bình luận, 3=tin nhắn",
                oldClrType: typeof(byte),
                oldType: "tinyint",
                oldComment: "Đối tượng: 1=bài viết, 2=bình luận");

            migrationBuilder.AlterColumn<Guid>(
                name: "DoiTuongId",
                table: "CamXuc",
                type: "uniqueidentifier",
                nullable: false,
                comment: "Id bài viết / bình luận / tin nhắn",
                oldClrType: typeof(Guid),
                oldType: "uniqueidentifier",
                oldComment: "Id bài viết / bình luận");

            migrationBuilder.CreateTable(
                name: "TinNhanDaAn",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    TinNhanId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Tin nhắn bị ẩn"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người đã ẩn tin"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_TinNhanDaAn", x => x.Id);
                    table.ForeignKey(
                        name: "FK_TinNhanDaAn_NguoiDung_NguoiDungId",
                        column: x => x.NguoiDungId,
                        principalTable: "NguoiDung",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_TinNhanDaAn_TinNhan_TinNhanId",
                        column: x => x.TinNhanId,
                        principalTable: "TinNhan",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Tin nhắn đã ẩn phía một người (xoá phía tôi)");

            migrationBuilder.CreateIndex(
                name: "IX_TinNhanDaAn_NgayCapNhat",
                table: "TinNhanDaAn",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_TinNhanDaAn_NguoiDungId_TinNhanId",
                table: "TinNhanDaAn",
                columns: new[] { "NguoiDungId", "TinNhanId" },
                unique: true,
                filter: "[NgayXoa] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_TinNhanDaAn_TinNhanId",
                table: "TinNhanDaAn",
                column: "TinNhanId");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "TinNhanDaAn");

            migrationBuilder.DropColumn(
                name: "LaChuyenTiep",
                table: "TinNhan");

            migrationBuilder.DropColumn(
                name: "ThuHoiTinLuc",
                table: "TinNhan");

            migrationBuilder.DropColumn(
                name: "SoNgayKetThucSau",
                table: "LichTrinhChiTiet");

            migrationBuilder.AlterColumn<byte>(
                name: "LoaiDoiTuong",
                table: "CamXuc",
                type: "tinyint",
                nullable: false,
                comment: "Đối tượng: 1=bài viết, 2=bình luận",
                oldClrType: typeof(byte),
                oldType: "tinyint",
                oldComment: "Đối tượng: 1=bài viết, 2=bình luận, 3=tin nhắn");

            migrationBuilder.AlterColumn<Guid>(
                name: "DoiTuongId",
                table: "CamXuc",
                type: "uniqueidentifier",
                nullable: false,
                comment: "Id bài viết / bình luận",
                oldClrType: typeof(Guid),
                oldType: "uniqueidentifier",
                oldComment: "Id bài viết / bình luận / tin nhắn");
        }
    }
}
