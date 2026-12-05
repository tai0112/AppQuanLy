using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class TyGiaTuDong : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AlterTable(
                name: "TyGia",
                comment: "Tỷ giá theo ngày (nhập tay hoặc tự động)",
                oldComment: "Tỷ giá nhập tay theo ngày");

            migrationBuilder.AddColumn<byte>(
                name: "Nguon",
                table: "TyGia",
                type: "tinyint",
                nullable: false,
                defaultValue: (byte)0,
                comment: "Nguồn: 0 = nhập tay, 1 = tự động (job lấy tỷ giá thị trường)");

            migrationBuilder.AddColumn<bool>(
                name: "TuDongTyGia",
                table: "TienTe",
                type: "bit",
                nullable: false,
                defaultValue: true, // tiền tệ đang có: bật tự động
                comment: "Tự động cập nhật tỷ giá hằng ngày so với tiền chính (mặc định bật)");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "Nguon",
                table: "TyGia");

            migrationBuilder.DropColumn(
                name: "TuDongTyGia",
                table: "TienTe");

            migrationBuilder.AlterTable(
                name: "TyGia",
                comment: "Tỷ giá nhập tay theo ngày",
                oldComment: "Tỷ giá theo ngày (nhập tay hoặc tự động)");
        }
    }
}
