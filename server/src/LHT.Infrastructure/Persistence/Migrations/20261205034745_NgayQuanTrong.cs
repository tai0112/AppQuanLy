using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class NgayQuanTrong : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<byte>(
                name: "CheDoDem",
                table: "LichTrinh",
                type: "tinyint",
                nullable: false,
                defaultValue: (byte)1,
                comment: "Chế độ đếm ngày quan trọng: 1 = đếm ngược tới lần tiếp theo, 2 = đếm xuôi từ ngày gốc");

            migrationBuilder.AddColumn<bool>(
                name: "LaNgayQuanTrong",
                table: "LichTrinh",
                type: "bit",
                nullable: false,
                defaultValue: false,
                comment: "Là ngày quan trọng (sinh nhật, kỷ niệm, ngày giỗ...) — hiện ở tab Ngày quan trọng");

            migrationBuilder.AddColumn<byte>(
                name: "LoaiLich",
                table: "LichTrinh",
                type: "tinyint",
                nullable: false,
                defaultValue: (byte)1,
                comment: "Loại lịch của ngày gốc: 1 = dương lịch, 2 = âm lịch Việt Nam");

            migrationBuilder.AddColumn<string>(
                name: "MocNhacJson",
                table: "LichTrinh",
                type: "nvarchar(max)",
                nullable: true,
                comment: "Mốc nhắc riêng của ngày quan trọng (JSON v1: days, time); NULL = dùng nhắc cũ");

            migrationBuilder.AddColumn<string>(
                name: "NgayAmJson",
                table: "LichTrinh",
                type: "nvarchar(max)",
                nullable: true,
                comment: "Ngày gốc âm lịch (JSON v1: y, m, d, leap, leapPolicy)");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "CheDoDem",
                table: "LichTrinh");

            migrationBuilder.DropColumn(
                name: "LaNgayQuanTrong",
                table: "LichTrinh");

            migrationBuilder.DropColumn(
                name: "LoaiLich",
                table: "LichTrinh");

            migrationBuilder.DropColumn(
                name: "MocNhacJson",
                table: "LichTrinh");

            migrationBuilder.DropColumn(
                name: "NgayAmJson",
                table: "LichTrinh");
        }
    }
}
