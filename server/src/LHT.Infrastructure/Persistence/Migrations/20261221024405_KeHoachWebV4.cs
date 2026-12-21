using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class KeHoachWebV4 : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<int>(
                name: "PhienBan",
                table: "HuTietKiem",
                type: "int",
                nullable: false,
                defaultValue: 0,
                comment: "Phiên bản sửa phía máy chủ (web). Máy chủ tự tăng; thiết bị gửi bản cũ hơn bị từ chối conflict");

            migrationBuilder.AddColumn<int>(
                name: "PhienBan",
                table: "DinhMuc",
                type: "int",
                nullable: false,
                defaultValue: 0,
                comment: "Phiên bản sửa phía máy chủ (web). Máy chủ tự tăng; thiết bị gửi bản cũ hơn bị từ chối conflict");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "PhienBan",
                table: "HuTietKiem");

            migrationBuilder.DropColumn(
                name: "PhienBan",
                table: "DinhMuc");
        }
    }
}
