using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class GioiHanVanHanh : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<string>(
                name: "MaTuongQuan",
                table: "NhatKyApi",
                type: "nvarchar(64)",
                maxLength: 64,
                nullable: true,
                comment: "Mã tương quan của yêu cầu (X-Correlation-Id) để nối nhật ký");

            migrationBuilder.CreateTable(
                name: "CauHinhGioiHan",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    KhoaCauHinh = table.Column<string>(type: "nvarchar(100)", maxLength: 100, nullable: false, comment: "Khoá ngưỡng (vd Uploads.MaxImageBytes)"),
                    GiaTri = table.Column<string>(type: "nvarchar(100)", maxLength: 100, nullable: false, comment: "Giá trị (chuỗi, đã kiểm tra biên)"),
                    NguoiTacDongId = table.Column<Guid>(type: "uniqueidentifier", nullable: true, comment: "Quản trị viên sửa gần nhất"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_CauHinhGioiHan", x => x.Id);
                },
                comment: "Ngưỡng vận hành quản trị ghi đè lúc chạy");

            migrationBuilder.CreateTable(
                name: "NhatKyGioiHan",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    KhoaCauHinh = table.Column<string>(type: "nvarchar(100)", maxLength: 100, nullable: false, comment: "Khoá ngưỡng / thao tác"),
                    GiaTriCu = table.Column<string>(type: "nvarchar(100)", maxLength: 100, nullable: true, comment: "Giá trị trước (NULL = theo cấu hình)"),
                    GiaTriMoi = table.Column<string>(type: "nvarchar(100)", maxLength: 100, nullable: true, comment: "Giá trị sau (NULL = trả về cấu hình)"),
                    NguoiTacDongId = table.Column<Guid>(type: "uniqueidentifier", nullable: true, comment: "Quản trị viên thực hiện"),
                    LyDo = table.Column<string>(type: "nvarchar(500)", maxLength: 500, nullable: true, comment: "Lý do"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_NhatKyGioiHan", x => x.Id);
                },
                comment: "Nhật ký sửa ngưỡng vận hành");

            migrationBuilder.CreateTable(
                name: "ThongKeTuChoi",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    NgayVN = table.Column<int>(type: "int", nullable: false, comment: "Ngày Việt Nam (yyyyMMdd)"),
                    MaTrangThai = table.Column<int>(type: "int", nullable: false, comment: "Mã HTTP: 413, 415, 422, 429, 503"),
                    Ma = table.Column<string>(type: "nvarchar(50)", maxLength: 50, nullable: false, comment: "Mã lỗi ổn định (PAYLOAD_TOO_LARGE, RATE_LIMITED…)"),
                    NhomChucNang = table.Column<string>(type: "nvarchar(60)", maxLength: 60, nullable: false, comment: "Nhóm chức năng (tên chính sách hoặc nhóm đường dẫn)"),
                    SoLan = table.Column<long>(type: "bigint", nullable: false, comment: "Số lần"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_ThongKeTuChoi", x => x.Id);
                },
                comment: "Thống kê yêu cầu bị từ chối");

            migrationBuilder.CreateIndex(
                name: "IX_CauHinhGioiHan_KhoaCauHinh",
                table: "CauHinhGioiHan",
                column: "KhoaCauHinh",
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_CauHinhGioiHan_NgayCapNhat",
                table: "CauHinhGioiHan",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_NhatKyGioiHan_NgayCapNhat",
                table: "NhatKyGioiHan",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_NhatKyGioiHan_NgayTao",
                table: "NhatKyGioiHan",
                column: "NgayTao");

            migrationBuilder.CreateIndex(
                name: "IX_ThongKeTuChoi_NgayCapNhat",
                table: "ThongKeTuChoi",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_ThongKeTuChoi_NgayVN_MaTrangThai_Ma_NhomChucNang",
                table: "ThongKeTuChoi",
                columns: new[] { "NgayVN", "MaTrangThai", "Ma", "NhomChucNang" },
                unique: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "CauHinhGioiHan");

            migrationBuilder.DropTable(
                name: "NhatKyGioiHan");

            migrationBuilder.DropTable(
                name: "ThongKeTuChoi");

            migrationBuilder.DropColumn(
                name: "MaTuongQuan",
                table: "NhatKyApi");
        }
    }
}
