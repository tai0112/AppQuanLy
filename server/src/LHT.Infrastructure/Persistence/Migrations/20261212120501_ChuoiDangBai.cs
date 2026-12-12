using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class ChuoiDangBai : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "ChuoiDangBai",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng"),
                    SoNgayHienTai = table.Column<int>(type: "int", nullable: false, comment: "Số ngày đăng của chuỗi hiện tại"),
                    SoNgayDaiNhat = table.Column<int>(type: "int", nullable: false, comment: "Số ngày đăng của chuỗi dài nhất"),
                    NgayDangCuoi = table.Column<DateOnly>(type: "date", nullable: true, comment: "Ngày đăng gần nhất (giờ Việt Nam)"),
                    TongSoNgayDang = table.Column<int>(type: "int", nullable: false, comment: "Số ngày có bài hợp lệ (tổng)"),
                    TinhLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tính (UTC)"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_ChuoiDangBai", x => x.Id);
                },
                comment: "Chuỗi đăng bài (bản tóm tắt tính từ bài viết + khôi phục)");

            migrationBuilder.CreateTable(
                name: "DotTinhLaiChuoiDangBai",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    ChayThu = table.Column<bool>(type: "bit", nullable: false, comment: "Chỉ chạy thử (không ghi kết quả)"),
                    NguoiChayId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người khởi chạy"),
                    DiemDungNguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: true, comment: "Điểm dừng: Id người dùng cuối đã xử lý"),
                    SoDaXuLy = table.Column<int>(type: "int", nullable: false, comment: "Số người đã xử lý"),
                    SoThayDoi = table.Column<int>(type: "int", nullable: false, comment: "Số người có kết quả khác bản đang lưu"),
                    HoanTatLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Hoàn tất lúc (UTC), NULL = chưa xong"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_DotTinhLaiChuoiDangBai", x => x.Id);
                },
                comment: "Đợt tính lại chuỗi đăng bài");

            migrationBuilder.CreateTable(
                name: "KhoiPhucChuoiDangBai",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng"),
                    NgayBoLo = table.Column<DateOnly>(type: "date", nullable: false, comment: "Ngày bỏ lỡ được nối (giờ Việt Nam)"),
                    NgayKhoiPhuc = table.Column<DateOnly>(type: "date", nullable: false, comment: "Ngày bấm khôi phục (giờ Việt Nam)"),
                    ThangTruLuot = table.Column<int>(type: "int", nullable: false, comment: "Tháng trừ lượt (yyyyMM, giờ Việt Nam)"),
                    MaYeuCau = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Mã yêu cầu do app sinh (gửi lại cùng mã không trừ thêm lượt)"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_KhoiPhucChuoiDangBai", x => x.Id);
                },
                comment: "Khôi phục chuỗi đăng bài");

            migrationBuilder.CreateTable(
                name: "NhatKyChuoiDangBai",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: true, comment: "Người dùng bị tác động (NULL = thao tác toàn hệ thống)"),
                    NguoiThucHienId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người thực hiện"),
                    ThaoTac = table.Column<string>(type: "nvarchar(40)", maxLength: 40, nullable: false, comment: "Thao tác: recompute / backfill / backfill-dry-run"),
                    LyDo = table.Column<string>(type: "nvarchar(500)", maxLength: 500, nullable: true, comment: "Lý do"),
                    TruocJson = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Kết quả trước (JSON)"),
                    SauJson = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Kết quả sau (JSON)"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_NhatKyChuoiDangBai", x => x.Id);
                },
                comment: "Nhật ký quản trị chuỗi đăng bài");

            migrationBuilder.CreateIndex(
                name: "IX_ChuoiDangBai_NgayCapNhat",
                table: "ChuoiDangBai",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_ChuoiDangBai_NguoiDungId",
                table: "ChuoiDangBai",
                column: "NguoiDungId",
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_ChuoiDangBai_SoNgayHienTai",
                table: "ChuoiDangBai",
                column: "SoNgayHienTai");

            migrationBuilder.CreateIndex(
                name: "IX_DotTinhLaiChuoiDangBai_NgayCapNhat",
                table: "DotTinhLaiChuoiDangBai",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_KhoiPhucChuoiDangBai_NgayCapNhat",
                table: "KhoiPhucChuoiDangBai",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_KhoiPhucChuoiDangBai_NguoiDungId_MaYeuCau",
                table: "KhoiPhucChuoiDangBai",
                columns: new[] { "NguoiDungId", "MaYeuCau" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_KhoiPhucChuoiDangBai_NguoiDungId_NgayBoLo",
                table: "KhoiPhucChuoiDangBai",
                columns: new[] { "NguoiDungId", "NgayBoLo" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_KhoiPhucChuoiDangBai_NguoiDungId_ThangTruLuot",
                table: "KhoiPhucChuoiDangBai",
                columns: new[] { "NguoiDungId", "ThangTruLuot" });

            migrationBuilder.CreateIndex(
                name: "IX_NhatKyChuoiDangBai_NgayCapNhat",
                table: "NhatKyChuoiDangBai",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_NhatKyChuoiDangBai_NguoiDungId_NgayTao",
                table: "NhatKyChuoiDangBai",
                columns: new[] { "NguoiDungId", "NgayTao" });
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "ChuoiDangBai");

            migrationBuilder.DropTable(
                name: "DotTinhLaiChuoiDangBai");

            migrationBuilder.DropTable(
                name: "KhoiPhucChuoiDangBai");

            migrationBuilder.DropTable(
                name: "NhatKyChuoiDangBai");
        }
    }
}
