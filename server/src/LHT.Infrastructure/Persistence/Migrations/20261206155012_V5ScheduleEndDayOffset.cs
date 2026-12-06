using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class V5ScheduleEndDayOffset : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<int>(
                name: "SoNgayKetThucSau",
                table: "LichTrinhChiTiet",
                type: "int",
                nullable: false,
                defaultValue: 0,
                comment: "Số ngày giờ kết thúc lệch so với ngày của hoạt động: 0 = cùng ngày, 1 = hôm sau (hoạt động qua đêm)");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "SoNgayKetThucSau",
                table: "LichTrinhChiTiet");
        }
    }
}
