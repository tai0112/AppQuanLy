using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class HanMucLuuTruAnh : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "GiuChoTaiLen",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    DungLuongGiuCho = table.Column<long>(type: "bigint", nullable: false, comment: "Số byte đang giữ chỗ"),
                    NgayVN = table.Column<int>(type: "int", nullable: false, comment: "Ngày Việt Nam đã cộng vào bộ đếm ngày (yyyyMMdd)"),
                    HetHanLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Giữ chỗ quá thời điểm này (UTC) mà chưa xong thì được hoàn lại"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng sở hữu bản ghi")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_GiuChoTaiLen", x => x.Id);
                    table.ForeignKey(
                        name: "FK_GiuChoTaiLen_NguoiDung_NguoiDungId",
                        column: x => x.NguoiDungId,
                        principalTable: "NguoiDung",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Giữ chỗ hạn mức cho upload đang xử lý");

            migrationBuilder.CreateTable(
                name: "HanMucLuuTru",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    DungLuongDaLuu = table.Column<long>(type: "bigint", nullable: false, comment: "Tổng byte ảnh đã lưu (đã quyết toán)"),
                    DungLuongDangGiu = table.Column<long>(type: "bigint", nullable: false, comment: "Tổng byte đang giữ chỗ cho upload chưa hoàn tất"),
                    SoUploadDangGiu = table.Column<int>(type: "int", nullable: false, comment: "Số upload đang giữ chỗ"),
                    NgayVN = table.Column<int>(type: "int", nullable: false, comment: "Ngày Việt Nam của bộ đếm ngày (yyyyMMdd)"),
                    SoAnhTrongNgay = table.Column<int>(type: "int", nullable: false, comment: "Số ảnh mới đã nhận trong ngày Việt Nam DayKey"),
                    DungLuongTrongNgay = table.Column<long>(type: "bigint", nullable: false, comment: "Tổng byte đầu vào đã nhận trong ngày Việt Nam DayKey"),
                    TinhLaiLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Lần gần nhất tính lại StoredBytes từ bảng tệp (UTC)"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng sở hữu bản ghi")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_HanMucLuuTru", x => x.Id);
                    table.ForeignKey(
                        name: "FK_HanMucLuuTru_NguoiDung_NguoiDungId",
                        column: x => x.NguoiDungId,
                        principalTable: "NguoiDung",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Hạn mức lưu trữ ảnh theo tài khoản");

            migrationBuilder.CreateIndex(
                name: "IX_GiuChoTaiLen_HetHanLuc",
                table: "GiuChoTaiLen",
                column: "HetHanLuc");

            migrationBuilder.CreateIndex(
                name: "IX_GiuChoTaiLen_NguoiDungId_NgayCapNhat",
                table: "GiuChoTaiLen",
                columns: new[] { "NguoiDungId", "NgayCapNhat" });

            migrationBuilder.CreateIndex(
                name: "IX_HanMucLuuTru_NguoiDungId",
                table: "HanMucLuuTru",
                column: "NguoiDungId",
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_HanMucLuuTru_NguoiDungId_NgayCapNhat",
                table: "HanMucLuuTru",
                columns: new[] { "NguoiDungId", "NgayCapNhat" });
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "GiuChoTaiLen");

            migrationBuilder.DropTable(
                name: "HanMucLuuTru");
        }
    }
}
