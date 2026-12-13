using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class DiChoTheoNganSach : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "DiChoKeHoach",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    Ten = table.Column<string>(type: "nvarchar(120)", maxLength: 120, nullable: false),
                    NganSachVnd = table.Column<long>(type: "bigint", nullable: false),
                    DuPhongPhanTram = table.Column<int>(type: "int", nullable: false),
                    CuaHangId = table.Column<Guid>(type: "uniqueidentifier", nullable: true),
                    DauVaoJson = table.Column<string>(type: "nvarchar(max)", nullable: true),
                    KetQuaJson = table.Column<string>(type: "nvarchar(max)", nullable: true),
                    ChupGiaLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false),
                    TrangThai = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: false, comment: "planned, shopping, done"),
                    GiaoDichId = table.Column<Guid>(type: "uniqueidentifier", nullable: true, comment: "Giao dịch chi đã tạo từ kế hoạch (chống tạo trùng)"),
                    PhienBanSua = table.Column<int>(type: "int", nullable: false, comment: "Phiên bản (chống ghi đè đồng thời)"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng sở hữu bản ghi")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_DiChoKeHoach", x => x.Id);
                    table.ForeignKey(
                        name: "FK_DiChoKeHoach_NguoiDung_NguoiDungId",
                        column: x => x.NguoiDungId,
                        principalTable: "NguoiDung",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Đi chợ: kế hoạch đi chợ của người dùng");

            migrationBuilder.CreateTable(
                name: "DiChoLoiThuThap",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    LuotThuThapId = table.Column<Guid>(type: "uniqueidentifier", nullable: true),
                    NguonId = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                    DuongDan = table.Column<string>(type: "nvarchar(500)", maxLength: 500, nullable: true),
                    Ma = table.Column<string>(type: "nvarchar(40)", maxLength: 40, nullable: false),
                    ChiTiet = table.Column<string>(type: "nvarchar(500)", maxLength: 500, nullable: true),
                    ThoiDiem = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_DiChoLoiThuThap", x => x.Id);
                },
                comment: "Đi chợ: lỗi thu thập theo trang (đã làm sạch)");

            migrationBuilder.CreateTable(
                name: "DiChoNguon",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    MaDinhDanh = table.Column<string>(type: "nvarchar(30)", maxLength: 30, nullable: false, comment: "Mã nguồn ổn định: winmart, go, bhx, thanhlong, csv"),
                    Ten = table.Column<string>(type: "nvarchar(120)", maxLength: 120, nullable: false, comment: "Tên hiển thị"),
                    LoaiBoDoc = table.Column<string>(type: "nvarchar(30)", maxLength: 30, nullable: false, comment: "Loại bộ đọc đã đăng ký trong code: winmart-next, jsonld, css, csv-manual (nhiều nguồn dùng chung được)"),
                    PhienBanCauHinhDangChay = table.Column<int>(type: "int", nullable: true, comment: "Phiên bản cấu hình đang chạy (NULL = chưa kích hoạt / cần cấu hình)"),
                    TrangChu = table.Column<string>(type: "nvarchar(300)", maxLength: 300, nullable: true, comment: "Trang chủ của nguồn"),
                    TenMienChoPhep = table.Column<string>(type: "nvarchar(300)", maxLength: 300, nullable: true, comment: "Hostname được phép tải (phân tách dấu phẩy), lấy từ cấu hình vận hành"),
                    DuongDanDieuKhoan = table.Column<string>(type: "nvarchar(300)", maxLength: 300, nullable: true, comment: "URL điều khoản trang bán hàng đã kiểm tra"),
                    BatThuThap = table.Column<bool>(type: "bit", nullable: false, comment: "Cho phép worker thu thập tự động"),
                    BatHienThi = table.Column<bool>(type: "bit", nullable: false, comment: "Cho phép hiển thị giá của nguồn này cho người dùng"),
                    TrangThaiThuThap = table.Column<string>(type: "nvarchar(20)", maxLength: 20, nullable: false, comment: "Trạng thái thu thập: pilot, approved, blocked, js_required, manual_only"),
                    TrangThaiHienThi = table.Column<string>(type: "nvarchar(20)", maxLength: 20, nullable: false, comment: "Trạng thái hiển thị: unverified, approved, denied"),
                    DanChung = table.Column<string>(type: "nvarchar(2000)", maxLength: 2000, nullable: true, comment: "Dẫn chứng kiểm tra (robots, điều khoản, giới hạn) — không chứa dữ liệu cá nhân"),
                    KiemTraLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Ngày kiểm tra điều khoản / robots gần nhất (UTC)"),
                    BatLich = table.Column<bool>(type: "bit", nullable: false, comment: "Bật lịch thu thập tự động"),
                    GioChay = table.Column<string>(type: "nvarchar(5)", maxLength: 5, nullable: false, comment: "Giờ chạy theo giờ Việt Nam, HH:mm"),
                    GianCachGiay = table.Column<int>(type: "int", nullable: false, comment: "Khoảng cách tối thiểu giữa hai yêu cầu tới cùng host (giây)"),
                    TamDungDen = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Tạm dừng thu thập tới thời điểm này (429, 403, parser hỏng)"),
                    LyDoTamDung = table.Column<string>(type: "nvarchar(200)", maxLength: 200, nullable: true, comment: "Lý do tạm dừng"),
                    ChayLanCuoiLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Lần chạy gần nhất"),
                    ThanhCongLanCuoiLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Lần chạy thành công gần nhất"),
                    MaLoiGanNhat = table.Column<string>(type: "nvarchar(40)", maxLength: 40, nullable: true, comment: "Mã lỗi lần chạy gần nhất"),
                    PhienBanBoDoc = table.Column<string>(type: "nvarchar(30)", maxLength: 30, nullable: true, comment: "Phiên bản parser"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_DiChoNguon", x => x.Id);
                },
                comment: "Đi chợ: nguồn giá (siêu thị, CSV) và trạng thái thu thập / hiển thị");

            migrationBuilder.CreateTable(
                name: "DiChoNguyenLieu",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    MaDinhDanh = table.Column<string>(type: "nvarchar(40)", maxLength: 40, nullable: false, comment: "Mã ổn định: egg, tofu, leafy, pork, rice…"),
                    Ten = table.Column<string>(type: "nvarchar(120)", maxLength: 120, nullable: false, comment: "Tên hiển thị"),
                    Nhom = table.Column<string>(type: "nvarchar(20)", maxLength: 20, nullable: false, comment: "Nhóm: egg, tofu, veg, meat, rice, other"),
                    DonViGoc = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: false, comment: "Đơn vị gốc: piece, g, ml, bunch"),
                    TuKhoa = table.Column<string>(type: "nvarchar(1000)", maxLength: 1000, nullable: true, comment: "Từ khoá không dấu để ghép tự động (phân tách |)"),
                    TuKhoaLoaiTru = table.Column<string>(type: "nvarchar(1000)", maxLength: 1000, nullable: true, comment: "Từ khoá loại trừ không dấu (phân tách |)"),
                    ThuTu = table.Column<int>(type: "int", nullable: false),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_DiChoNguyenLieu", x => x.Id);
                },
                comment: "Đi chợ: nguyên liệu chuẩn để ghép sản phẩm các nguồn");

            migrationBuilder.CreateTable(
                name: "DiChoTienTrinh",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    MaTienTrinh = table.Column<string>(type: "nvarchar(80)", maxLength: 80, nullable: false),
                    TenMay = table.Column<string>(type: "nvarchar(120)", maxLength: 120, nullable: false),
                    PhienBan = table.Column<string>(type: "nvarchar(60)", maxLength: 60, nullable: true),
                    HeDieuHanh = table.Column<string>(type: "nvarchar(60)", maxLength: 60, nullable: true),
                    CheDo = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: false),
                    BatDauLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false),
                    NhipSongLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_DiChoTienTrinh", x => x.Id);
                },
                comment: "Đi chợ: tiến trình worker và nhịp sống");

            migrationBuilder.CreateTable(
                name: "DiChoMonCanMua",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    KeHoachDiChoId = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                    MaNguyenLieu = table.Column<string>(type: "nvarchar(40)", maxLength: 40, nullable: false),
                    Ten = table.Column<string>(type: "nvarchar(300)", maxLength: 300, nullable: false),
                    SanPhamNguonId = table.Column<Guid>(type: "uniqueidentifier", nullable: true),
                    GiaHienTaiId = table.Column<Guid>(type: "uniqueidentifier", nullable: true),
                    SoGoiMua = table.Column<int>(type: "int", nullable: false),
                    QuyCach = table.Column<string>(type: "nvarchar(120)", maxLength: 120, nullable: true),
                    DonGiaVnd = table.Column<long>(type: "bigint", nullable: true),
                    DuKienVnd = table.Column<long>(type: "bigint", nullable: true),
                    ThucTraVnd = table.Column<long>(type: "bigint", nullable: true),
                    DaMua = table.Column<bool>(type: "bit", nullable: false),
                    LaTamTinh = table.Column<bool>(type: "bit", nullable: false),
                    ThuTu = table.Column<int>(type: "int", nullable: false),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng sở hữu bản ghi")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_DiChoMonCanMua", x => x.Id);
                    table.ForeignKey(
                        name: "FK_DiChoMonCanMua_DiChoKeHoach_KeHoachDiChoId",
                        column: x => x.KeHoachDiChoId,
                        principalTable: "DiChoKeHoach",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_DiChoMonCanMua_NguoiDung_NguoiDungId",
                        column: x => x.NguoiDungId,
                        principalTable: "NguoiDung",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Đi chợ: món cần mua trong kế hoạch");

            migrationBuilder.CreateTable(
                name: "DiChoCuaHang",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    NguonId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Nguồn"),
                    Ma = table.Column<string>(type: "nvarchar(60)", maxLength: 60, nullable: false, comment: "Mã phạm vi trong nguồn, không null (vd web-default, csv:q1)"),
                    Ten = table.Column<string>(type: "nvarchar(200)", maxLength: 200, nullable: false, comment: "Tên hiển thị"),
                    KhuVuc = table.Column<string>(type: "nvarchar(20)", maxLength: 20, nullable: false, comment: "Khu vực (mã tỉnh / VN)"),
                    Kenh = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: false, comment: "Kênh: online, instore"),
                    MaTaiNguon = table.Column<string>(type: "nvarchar(60)", maxLength: 60, nullable: true, comment: "Mã cửa hàng tại nguồn (nếu có)"),
                    DaXacMinhChiNhanh = table.Column<bool>(type: "bit", nullable: false, comment: "Đã có bằng chứng giá thuộc đúng chi nhánh này"),
                    DiaChi = table.Column<string>(type: "nvarchar(300)", maxLength: 300, nullable: true, comment: "Địa chỉ (nếu có)"),
                    DangBat = table.Column<bool>(type: "bit", nullable: false, comment: "Đang dùng"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_DiChoCuaHang", x => x.Id);
                    table.ForeignKey(
                        name: "FK_DiChoCuaHang_DiChoNguon_NguonId",
                        column: x => x.NguonId,
                        principalTable: "DiChoNguon",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Đi chợ: cửa hàng / phạm vi bán của một nguồn");

            migrationBuilder.CreateTable(
                name: "DiChoLuotThuThap",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    NguonId = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                    PhamVi = table.Column<string>(type: "nvarchar(60)", maxLength: 60, nullable: false, comment: "Phạm vi (cửa hàng) của lượt"),
                    KhoaLuotChay = table.Column<string>(type: "nvarchar(80)", maxLength: 80, nullable: false, comment: "Kỳ chạy: sched:yyyy-MM-dd hoặc manual:<id> — duy nhất cùng nguồn + phạm vi"),
                    KieuKichHoat = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: false, comment: "schedule, manual, cli"),
                    TrangThai = table.Column<string>(type: "nvarchar(12)", maxLength: 12, nullable: false, comment: "queued, running, succeeded, partial, failed, deferred, canceled"),
                    ChuGiuViec = table.Column<string>(type: "nvarchar(80)", maxLength: 80, nullable: true),
                    GiuViecDen = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true),
                    NhipSongLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true),
                    DiemDung = table.Column<int>(type: "int", nullable: false, comment: "Số URL đã xử lý xong (chạy tiếp từ đây)"),
                    SoUrl = table.Column<int>(type: "int", nullable: false),
                    SoDaDoc = table.Column<int>(type: "int", nullable: false),
                    SoDat = table.Column<int>(type: "int", nullable: false),
                    SoLoi = table.Column<int>(type: "int", nullable: false),
                    SoBoQua = table.Column<int>(type: "int", nullable: false),
                    SoLanThu = table.Column<int>(type: "int", nullable: false),
                    MaLoi = table.Column<string>(type: "nvarchar(40)", maxLength: 40, nullable: true),
                    BatDauLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true),
                    KetThucLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true),
                    PhienBanBoDoc = table.Column<string>(type: "nvarchar(30)", maxLength: 30, nullable: true),
                    NguoiYeuCauId = table.Column<Guid>(type: "uniqueidentifier", nullable: true, comment: "Người yêu cầu chạy tay"),
                    GioiHan = table.Column<int>(type: "int", nullable: true, comment: "Giới hạn số URL của lượt"),
                    LaDuLieuThu = table.Column<bool>(type: "bit", nullable: false),
                    KieuLuot = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: false, comment: "crawl (ghi giá) hoặc preview (chạy thử, chỉ lưu báo cáo tạm)"),
                    PhienBanCauHinh = table.Column<int>(type: "int", nullable: true, comment: "Phiên bản cấu hình nguồn dùng cho lượt này"),
                    BaoCaoJson = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Báo cáo tạm của lượt chạy thử (tối đa 10 mặt hàng, không phải bảng giá)"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_DiChoLuotThuThap", x => x.Id);
                    table.ForeignKey(
                        name: "FK_DiChoLuotThuThap_DiChoNguon_NguonId",
                        column: x => x.NguonId,
                        principalTable: "DiChoNguon",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Đi chợ: lượt thu thập (hàng đợi SQL, lease, checkpoint)");

            migrationBuilder.CreateTable(
                name: "DiChoPhienBanCauHinh",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    NguonId = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                    PhienBan = table.Column<int>(type: "int", nullable: false, comment: "Số phiên bản tăng dần trong nguồn"),
                    LoaiBoDoc = table.Column<string>(type: "nvarchar(30)", maxLength: 30, nullable: false, comment: "Loại bộ đọc của phiên bản"),
                    CauHinhJson = table.Column<string>(type: "nvarchar(max)", nullable: false, comment: "Cấu hình JSON (schema 1)"),
                    MaBamCauHinh = table.Column<string>(type: "nvarchar(64)", maxLength: 64, nullable: false, comment: "SHA-256 cấu hình đã chuẩn hoá — chống kích hoạt bản đã bị thay sau khi thử"),
                    TrangThai = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: false, comment: "draft, testing, passed, failed, active, retired"),
                    LuotThuId = table.Column<Guid>(type: "uniqueidentifier", nullable: true),
                    ThuLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true),
                    KetQuaThu = table.Column<string>(type: "nvarchar(500)", maxLength: 500, nullable: true),
                    NguoiTaoId = table.Column<Guid>(type: "uniqueidentifier", nullable: true),
                    NguoiKichHoatId = table.Column<Guid>(type: "uniqueidentifier", nullable: true),
                    KichHoatLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true),
                    GhiChuThayDoi = table.Column<string>(type: "nvarchar(300)", maxLength: 300, nullable: true),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_DiChoPhienBanCauHinh", x => x.Id);
                    table.ForeignKey(
                        name: "FK_DiChoPhienBanCauHinh_DiChoNguon_NguonId",
                        column: x => x.NguonId,
                        principalTable: "DiChoNguon",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Đi chợ: phiên bản cấu hình nguồn (nháp, chạy thử, kích hoạt, quay lại)");

            migrationBuilder.CreateTable(
                name: "DiChoSanPhamNguon",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    NguonId = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                    NguyenLieuId = table.Column<Guid>(type: "uniqueidentifier", nullable: true, comment: "Nguyên liệu chuẩn đã ghép (NULL = chưa ghép)"),
                    MaSkuNguon = table.Column<string>(type: "nvarchar(60)", maxLength: 60, nullable: false, comment: "SKU tại nguồn"),
                    BienThe = table.Column<string>(type: "nvarchar(30)", maxLength: 30, nullable: false, comment: "Biến thể / đơn vị bán tại nguồn (HOP, KG, GOI…)"),
                    Ten = table.Column<string>(type: "nvarchar(300)", maxLength: 300, nullable: false, comment: "Tên gốc tại nguồn"),
                    ThuongHieu = table.Column<string>(type: "nvarchar(120)", maxLength: 120, nullable: true),
                    MaVach = table.Column<string>(type: "nvarchar(20)", maxLength: 20, nullable: true, comment: "Mã vạch GTIN dạng chuỗi (nếu có)"),
                    LuongMoiGoi = table.Column<decimal>(type: "decimal(19,4)", precision: 19, scale: 4, nullable: true, comment: "Lượng tịnh mỗi gói theo đơn vị PackUnit (NULL = chưa rõ)"),
                    DonViLuong = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: true, comment: "Đơn vị lượng tịnh: piece, g, ml, bunch"),
                    SoGoi = table.Column<int>(type: "int", nullable: false, comment: "Số gói trong một đơn vị bán"),
                    HangCanKy = table.Column<bool>(type: "bit", nullable: false, comment: "Hàng cân ký (giá theo kg, lượng thực tế theo lần cân)"),
                    DuongDan = table.Column<string>(type: "nvarchar(500)", maxLength: 500, nullable: true, comment: "URL trang sản phẩm công khai"),
                    TrangThaiGhep = table.Column<string>(type: "nvarchar(12)", maxLength: 12, nullable: false, comment: "Trạng thái ghép: auto, confirmed, rejected, none"),
                    Etag = table.Column<string>(type: "nvarchar(120)", maxLength: 120, nullable: true, comment: "ETag lần tải trước"),
                    LastModified = table.Column<string>(type: "nvarchar(60)", maxLength: 60, nullable: true, comment: "Last-Modified lần tải trước"),
                    LaDuLieuThu = table.Column<bool>(type: "bit", nullable: false, comment: "Dữ liệu thử (fixture) — không hiển thị ở production"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_DiChoSanPhamNguon", x => x.Id);
                    table.ForeignKey(
                        name: "FK_DiChoSanPhamNguon_DiChoNguon_NguonId",
                        column: x => x.NguonId,
                        principalTable: "DiChoNguon",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_DiChoSanPhamNguon_DiChoNguyenLieu_NguyenLieuId",
                        column: x => x.NguyenLieuId,
                        principalTable: "DiChoNguyenLieu",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Đi chợ: sản phẩm theo nguồn (SKU, quy cách, ghép nguyên liệu)");

            migrationBuilder.CreateTable(
                name: "DiChoGiaHienTai",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    SanPhamNguonId = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                    CuaHangId = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                    Kenh = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: false, comment: "Kênh: online, instore"),
                    LoaiGia = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: false, comment: "Loại giá: regular, promo, member, combo"),
                    GiaVnd = table.Column<long>(type: "bigint", nullable: false, comment: "Giá hiện tại (đồng)"),
                    GiaGocVnd = table.Column<long>(type: "bigint", nullable: true, comment: "Giá gốc / gạch ngang (đồng)"),
                    TonKho = table.Column<string>(type: "nvarchar(14)", maxLength: 14, nullable: false, comment: "Tồn kho: in_stock, out_of_stock, unknown"),
                    DieuKien = table.Column<string>(type: "nvarchar(300)", maxLength: 300, nullable: true, comment: "Điều kiện áp dụng (số lượng, hội viên…)"),
                    QuanSatLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Lần đầu thấy giá này"),
                    XacNhanLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Lần gần nhất xác nhận giá vẫn vậy"),
                    HieuLucDen = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Hết hiệu lực (ưu đãi)"),
                    NguonChungCu = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: false, comment: "Nguồn chứng cứ: crawl, csv, manual"),
                    DuongDanChungCu = table.Column<string>(type: "nvarchar(500)", maxLength: 500, nullable: true, comment: "URL chứng cứ"),
                    GiaChoDuyetVnd = table.Column<long>(type: "bigint", nullable: true, comment: "Giá mới nghi bất thường đang chờ duyệt (giá hiện hành giữ nguyên)"),
                    LyDoChoDuyet = table.Column<string>(type: "nvarchar(200)", maxLength: 200, nullable: true, comment: "Lý do chờ duyệt"),
                    ChoDuyetLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true),
                    LaDuLieuThu = table.Column<bool>(type: "bit", nullable: false, comment: "Dữ liệu thử (fixture)"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_DiChoGiaHienTai", x => x.Id);
                    table.ForeignKey(
                        name: "FK_DiChoGiaHienTai_DiChoCuaHang_CuaHangId",
                        column: x => x.CuaHangId,
                        principalTable: "DiChoCuaHang",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_DiChoGiaHienTai_DiChoSanPhamNguon_SanPhamNguonId",
                        column: x => x.SanPhamNguonId,
                        principalTable: "DiChoSanPhamNguon",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Đi chợ: giá hiện hành theo SKU, phạm vi, kênh, loại giá");

            migrationBuilder.CreateTable(
                name: "DiChoLichSuGia",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    GiaHienTaiId = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                    GiaVnd = table.Column<long>(type: "bigint", nullable: false),
                    GiaGocVnd = table.Column<long>(type: "bigint", nullable: true),
                    TonKho = table.Column<string>(type: "nvarchar(14)", maxLength: 14, nullable: false),
                    DieuKien = table.Column<string>(type: "nvarchar(300)", maxLength: 300, nullable: true),
                    QuanSatLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false),
                    KhoaLuotChay = table.Column<string>(type: "nvarchar(80)", maxLength: 80, nullable: false, comment: "Khoá lượt chạy (chống ghi trùng khi chạy lại)"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_DiChoLichSuGia", x => x.Id);
                    table.ForeignKey(
                        name: "FK_DiChoLichSuGia_DiChoGiaHienTai_GiaHienTaiId",
                        column: x => x.GiaHienTaiId,
                        principalTable: "DiChoGiaHienTai",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Đi chợ: lịch sử thay đổi giá (chỉ thêm khi đổi)");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoCuaHang_KhuVuc_DangBat",
                table: "DiChoCuaHang",
                columns: new[] { "KhuVuc", "DangBat" });

            migrationBuilder.CreateIndex(
                name: "IX_DiChoCuaHang_NgayCapNhat",
                table: "DiChoCuaHang",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoCuaHang_NguonId_Ma",
                table: "DiChoCuaHang",
                columns: new[] { "NguonId", "Ma" },
                unique: true,
                filter: "[NgayXoa] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoGiaHienTai_CuaHangId_XacNhanLuc",
                table: "DiChoGiaHienTai",
                columns: new[] { "CuaHangId", "XacNhanLuc" });

            migrationBuilder.CreateIndex(
                name: "IX_DiChoGiaHienTai_NgayCapNhat",
                table: "DiChoGiaHienTai",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoGiaHienTai_SanPhamNguonId_CuaHangId_Kenh_LoaiGia",
                table: "DiChoGiaHienTai",
                columns: new[] { "SanPhamNguonId", "CuaHangId", "Kenh", "LoaiGia" },
                unique: true,
                filter: "[NgayXoa] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoKeHoach_NguoiDungId_NgayCapNhat",
                table: "DiChoKeHoach",
                columns: new[] { "NguoiDungId", "NgayCapNhat" });

            migrationBuilder.CreateIndex(
                name: "IX_DiChoLichSuGia_GiaHienTaiId_KhoaLuotChay",
                table: "DiChoLichSuGia",
                columns: new[] { "GiaHienTaiId", "KhoaLuotChay" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_DiChoLichSuGia_GiaHienTaiId_QuanSatLuc",
                table: "DiChoLichSuGia",
                columns: new[] { "GiaHienTaiId", "QuanSatLuc" },
                descending: new[] { false, true });

            migrationBuilder.CreateIndex(
                name: "IX_DiChoLichSuGia_NgayCapNhat",
                table: "DiChoLichSuGia",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoLoiThuThap_LuotThuThapId",
                table: "DiChoLoiThuThap",
                column: "LuotThuThapId");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoLoiThuThap_NgayCapNhat",
                table: "DiChoLoiThuThap",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoLoiThuThap_NguonId_ThoiDiem",
                table: "DiChoLoiThuThap",
                columns: new[] { "NguonId", "ThoiDiem" },
                descending: new[] { false, true });

            migrationBuilder.CreateIndex(
                name: "IX_DiChoLuotThuThap_NgayCapNhat",
                table: "DiChoLuotThuThap",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoLuotThuThap_NguonId_PhamVi_KhoaLuotChay",
                table: "DiChoLuotThuThap",
                columns: new[] { "NguonId", "PhamVi", "KhoaLuotChay" },
                unique: true,
                filter: "[NgayXoa] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoLuotThuThap_TrangThai_GiuViecDen",
                table: "DiChoLuotThuThap",
                columns: new[] { "TrangThai", "GiuViecDen" });

            migrationBuilder.CreateIndex(
                name: "IX_DiChoMonCanMua_KeHoachDiChoId_ThuTu",
                table: "DiChoMonCanMua",
                columns: new[] { "KeHoachDiChoId", "ThuTu" });

            migrationBuilder.CreateIndex(
                name: "IX_DiChoMonCanMua_NguoiDungId_NgayCapNhat",
                table: "DiChoMonCanMua",
                columns: new[] { "NguoiDungId", "NgayCapNhat" });

            migrationBuilder.CreateIndex(
                name: "IX_DiChoNguon_MaDinhDanh",
                table: "DiChoNguon",
                column: "MaDinhDanh",
                unique: true,
                filter: "[NgayXoa] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoNguon_NgayCapNhat",
                table: "DiChoNguon",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoNguyenLieu_MaDinhDanh",
                table: "DiChoNguyenLieu",
                column: "MaDinhDanh",
                unique: true,
                filter: "[NgayXoa] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoNguyenLieu_NgayCapNhat",
                table: "DiChoNguyenLieu",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoPhienBanCauHinh_NgayCapNhat",
                table: "DiChoPhienBanCauHinh",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoPhienBanCauHinh_NguonId_PhienBan",
                table: "DiChoPhienBanCauHinh",
                columns: new[] { "NguonId", "PhienBan" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_DiChoSanPhamNguon_NgayCapNhat",
                table: "DiChoSanPhamNguon",
                column: "NgayCapNhat");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoSanPhamNguon_NguonId_MaSkuNguon_BienThe",
                table: "DiChoSanPhamNguon",
                columns: new[] { "NguonId", "MaSkuNguon", "BienThe" },
                unique: true,
                filter: "[NgayXoa] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoSanPhamNguon_NguyenLieuId_TrangThaiGhep",
                table: "DiChoSanPhamNguon",
                columns: new[] { "NguyenLieuId", "TrangThaiGhep" });

            migrationBuilder.CreateIndex(
                name: "IX_DiChoTienTrinh_MaTienTrinh",
                table: "DiChoTienTrinh",
                column: "MaTienTrinh",
                unique: true,
                filter: "[NgayXoa] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_DiChoTienTrinh_NgayCapNhat",
                table: "DiChoTienTrinh",
                column: "NgayCapNhat");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "DiChoLichSuGia");

            migrationBuilder.DropTable(
                name: "DiChoLoiThuThap");

            migrationBuilder.DropTable(
                name: "DiChoLuotThuThap");

            migrationBuilder.DropTable(
                name: "DiChoMonCanMua");

            migrationBuilder.DropTable(
                name: "DiChoPhienBanCauHinh");

            migrationBuilder.DropTable(
                name: "DiChoTienTrinh");

            migrationBuilder.DropTable(
                name: "DiChoGiaHienTai");

            migrationBuilder.DropTable(
                name: "DiChoKeHoach");

            migrationBuilder.DropTable(
                name: "DiChoCuaHang");

            migrationBuilder.DropTable(
                name: "DiChoSanPhamNguon");

            migrationBuilder.DropTable(
                name: "DiChoNguon");

            migrationBuilder.DropTable(
                name: "DiChoNguyenLieu");
        }
    }
}
