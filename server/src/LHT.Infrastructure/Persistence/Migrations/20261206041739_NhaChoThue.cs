using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace LHT.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class NhaChoThue : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "NguoiThue",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    Ten = table.Column<string>(type: "nvarchar(150)", maxLength: 150, nullable: false, comment: "Tên người thuê"),
                    SoDienThoai = table.Column<string>(type: "nvarchar(30)", maxLength: 30, nullable: true, comment: "Số điện thoại (tuỳ chọn)"),
                    DaLuuTru = table.Column<bool>(type: "bit", nullable: false, comment: "Đã lưu trữ"),
                    GhiChu = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Ghi chú"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng sở hữu bản ghi")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_NguoiThue", x => x.Id);
                    table.ForeignKey(
                        name: "FK_NguoiThue_NguoiDung_NguoiDungId",
                        column: x => x.NguoiDungId,
                        principalTable: "NguoiDung",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Người thuê (không cần tài khoản LinTin)");

            migrationBuilder.CreateTable(
                name: "NhaChoThue",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    Ten = table.Column<string>(type: "nvarchar(150)", maxLength: 150, nullable: false, comment: "Tên nhà"),
                    DiaChi = table.Column<string>(type: "nvarchar(300)", maxLength: 300, nullable: true, comment: "Địa chỉ (tuỳ chọn)"),
                    MaTienTe = table.Column<string>(type: "nvarchar(10)", maxLength: 10, nullable: false, comment: "Tiền tệ của nhà (MVP: VND)"),
                    NgayChotSo = table.Column<byte>(type: "tinyint", nullable: true, comment: "Ngày chốt chỉ số hằng tháng (1–31, NULL = không nhắc)"),
                    NgayHanThu = table.Column<byte>(type: "tinyint", nullable: true, comment: "Ngày hạn thu hằng tháng (1–31, NULL = không đặt)"),
                    ThuTu = table.Column<int>(type: "int", nullable: false, comment: "Thứ tự hiển thị"),
                    DaLuuTru = table.Column<bool>(type: "bit", nullable: false, comment: "Đã lưu trữ (không xoá dữ liệu đã tham chiếu)"),
                    GhiChu = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Ghi chú"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng sở hữu bản ghi")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_NhaChoThue", x => x.Id);
                    table.ForeignKey(
                        name: "FK_NhaChoThue_NguoiDung_NguoiDungId",
                        column: x => x.NguoiDungId,
                        principalTable: "NguoiDung",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Nhà cho thuê");

            migrationBuilder.CreateTable(
                name: "KyThuTien",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    NhaChoThueId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Nhà"),
                    Ky = table.Column<DateOnly>(type: "date", nullable: false, comment: "Kỳ (ngày đầu tháng)"),
                    NgayBatDau = table.Column<DateOnly>(type: "date", nullable: false, comment: "Ngày bắt đầu kỳ"),
                    NgayKetThuc = table.Column<DateOnly>(type: "date", nullable: false, comment: "Ngày kết thúc kỳ"),
                    TrangThai = table.Column<byte>(type: "tinyint", nullable: false, comment: "Trạng thái: 1=đang mở, 2=đã quyết toán"),
                    PhienBan = table.Column<int>(type: "int", nullable: false, comment: "Phiên bản (tăng mỗi lần chốt / mở lại) — phát hiện xung đột hai thiết bị"),
                    QuyetToanLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm quyết toán"),
                    KetQuaQuyetToanJson = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Kết quả quyết toán đã chốt (JSON)"),
                    XuLyChenhLech = table.Column<byte>(type: "tinyint", nullable: true, comment: "Xử lý chênh lệch: 1=giữ, 2=hoàn lại, 3=chuyển kỳ sau, 4=chủ nhà bù, 5=thu bổ sung"),
                    LichSuJson = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Lịch sử chốt / mở lại (JSON)"),
                    GhiChu = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Ghi chú"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng sở hữu bản ghi")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_KyThuTien", x => x.Id);
                    table.ForeignKey(
                        name: "FK_KyThuTien_NguoiDung_NguoiDungId",
                        column: x => x.NguoiDungId,
                        principalTable: "NguoiDung",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_KyThuTien_NhaChoThue_NhaChoThueId",
                        column: x => x.NhaChoThueId,
                        principalTable: "NhaChoThue",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Kỳ thu tiền dịch vụ (mỗi nhà một kỳ / tháng)");

            migrationBuilder.CreateTable(
                name: "MauPhiDichVu",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    NhaChoThueId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Nhà"),
                    Ten = table.Column<string>(type: "nvarchar(150)", maxLength: 150, nullable: false, comment: "Tên khoản"),
                    NhomPhi = table.Column<byte>(type: "tinyint", nullable: false, comment: "Nhóm: 1=điện, 2=nước, 3=mạng, 4=thang máy, 5=bảo dưỡng, 6=vệ sinh/rác, 7=tiền thuê, 9=khác"),
                    CachThu = table.Column<byte>(type: "tinyint", nullable: false, comment: "Cách thu: 1=cố định, 2=theo công tơ, 3=số lượng × đơn giá, 4=nhập tay, 5=phần trăm"),
                    MucThu = table.Column<decimal>(type: "decimal(19,4)", precision: 19, scale: 4, nullable: false, comment: "Số tiền / đơn giá / phần trăm tuỳ cách thu"),
                    LoaiCongTo = table.Column<byte>(type: "tinyint", nullable: true, comment: "Loại công tơ khi thu theo công tơ: 1=điện, 2=nước"),
                    CachPhanBo = table.Column<byte>(type: "tinyint", nullable: false, comment: "Phân bổ: 1=mỗi người thuê, 2=mỗi tầng thuê, 3=chia đều, 4=theo số người, 5=tỷ lệ, 6=theo tiêu thụ, 7=nhập tay"),
                    ChuKyThang = table.Column<byte>(type: "tinyint", nullable: false, comment: "Chu kỳ thu (tháng)"),
                    KyBatDau = table.Column<DateOnly>(type: "date", nullable: false, comment: "Áp dụng từ kỳ"),
                    KyKetThuc = table.Column<DateOnly>(type: "date", nullable: true, comment: "Ngừng áp dụng từ kỳ (NULL = còn áp dụng)"),
                    CoSoPhanTramJson = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Các khoản làm cơ sở tính phần trăm (JSON mảng Id, không gồm khoản phần trăm)"),
                    TyLeJson = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Tỷ lệ theo người thuê (JSON {tenantId: %})"),
                    LichSuDonGiaJson = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Lịch sử đơn giá theo kỳ (JSON [{from, amount}])"),
                    ThuTu = table.Column<int>(type: "int", nullable: false, comment: "Thứ tự"),
                    DaLuuTru = table.Column<bool>(type: "bit", nullable: false, comment: "Đã lưu trữ"),
                    GhiChu = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Ghi chú"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng sở hữu bản ghi")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_MauPhiDichVu", x => x.Id);
                    table.ForeignKey(
                        name: "FK_MauPhiDichVu_NguoiDung_NguoiDungId",
                        column: x => x.NguoiDungId,
                        principalTable: "NguoiDung",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_MauPhiDichVu_NhaChoThue_NhaChoThueId",
                        column: x => x.NhaChoThueId,
                        principalTable: "NhaChoThue",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Mẫu khoản phí dịch vụ của nhà (thu độc lập với hoá đơn chi)");

            migrationBuilder.CreateTable(
                name: "TangNhaThue",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    NhaChoThueId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Nhà"),
                    Ten = table.Column<string>(type: "nvarchar(100)", maxLength: 100, nullable: false, comment: "Tên tầng"),
                    ThuTu = table.Column<int>(type: "int", nullable: false, comment: "Thứ tự hiển thị (đổi thứ tự không đổi Id)"),
                    DaLuuTru = table.Column<bool>(type: "bit", nullable: false, comment: "Đã lưu trữ"),
                    GhiChu = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Ghi chú"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng sở hữu bản ghi")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_TangNhaThue", x => x.Id);
                    table.ForeignKey(
                        name: "FK_TangNhaThue_NguoiDung_NguoiDungId",
                        column: x => x.NguoiDungId,
                        principalTable: "NguoiDung",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_TangNhaThue_NhaChoThue_NhaChoThueId",
                        column: x => x.NhaChoThueId,
                        principalTable: "NhaChoThue",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Tầng của nhà cho thuê (tên tuỳ ý: Tầng 1, Hầm, Lửng…)");

            migrationBuilder.CreateTable(
                name: "HoaDonDichVu",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    KyThuTienId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Kỳ thu"),
                    NhomPhi = table.Column<byte>(type: "tinyint", nullable: false, comment: "Nhóm phí"),
                    MauPhiId = table.Column<Guid>(type: "uniqueidentifier", nullable: true, comment: "Khoản phí (tuỳ chọn)"),
                    NhaCungCap = table.Column<string>(type: "nvarchar(150)", maxLength: 150, nullable: true, comment: "Nhà cung cấp"),
                    SoHoaDon = table.Column<string>(type: "nvarchar(100)", maxLength: 100, nullable: true, comment: "Số hoá đơn"),
                    SoTien = table.Column<decimal>(type: "decimal(19,4)", precision: 19, scale: 4, nullable: false, comment: "Giá trị hoá đơn"),
                    TrangThaiDuLieu = table.Column<byte>(type: "tinyint", nullable: false, comment: "Trạng thái dữ liệu: 1=đã nhập, 2=xác nhận không phát sinh"),
                    HanTra = table.Column<DateOnly>(type: "date", nullable: true, comment: "Hạn trả"),
                    TepTinId = table.Column<Guid>(type: "uniqueidentifier", nullable: true, comment: "Ảnh hoá đơn"),
                    NhomChiaKyId = table.Column<Guid>(type: "uniqueidentifier", nullable: true, comment: "Nhóm hoá đơn chia nhiều kỳ (cùng một hoá đơn gốc)"),
                    GhiChu = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Ghi chú"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng sở hữu bản ghi")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_HoaDonDichVu", x => x.Id);
                    table.ForeignKey(
                        name: "FK_HoaDonDichVu_KyThuTien_KyThuTienId",
                        column: x => x.KyThuTienId,
                        principalTable: "KyThuTien",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_HoaDonDichVu_NguoiDung_NguoiDungId",
                        column: x => x.NguoiDungId,
                        principalTable: "NguoiDung",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Hoá đơn thực tế của nhà cung cấp (EVN, nước, mạng…) thuộc kỳ dịch vụ");

            migrationBuilder.CreateTable(
                name: "PhanBoThuChi",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    GiaoDichId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Giao dịch thu / chi thật"),
                    LoaiPhanBo = table.Column<byte>(type: "tinyint", nullable: false, comment: "Đối tượng: 1=phiếu thu, 2=hoá đơn"),
                    PhieuHoacHoaDonId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Phiếu thu / hoá đơn"),
                    KyThuTienId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Kỳ thu"),
                    SoTien = table.Column<decimal>(type: "decimal(19,4)", precision: 19, scale: 4, nullable: false, comment: "Số tiền phân bổ"),
                    GhiChu = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Ghi chú"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng sở hữu bản ghi")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_PhanBoThuChi", x => x.Id);
                    table.ForeignKey(
                        name: "FK_PhanBoThuChi_KyThuTien_KyThuTienId",
                        column: x => x.KyThuTienId,
                        principalTable: "KyThuTien",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_PhanBoThuChi_NguoiDung_NguoiDungId",
                        column: x => x.NguoiDungId,
                        principalTable: "NguoiDung",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Phân bổ giao dịch thực thu / thực chi cho phiếu thu hoặc hoá đơn");

            migrationBuilder.CreateTable(
                name: "PhieuThuTien",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    KyThuTienId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Kỳ thu"),
                    NguoiThueId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người thuê"),
                    TrangThai = table.Column<byte>(type: "tinyint", nullable: false, comment: "Trạng thái: 1=nháp, 2=đã phát hành, 3=đã huỷ"),
                    PhienBan = table.Column<int>(type: "int", nullable: false, comment: "Phiên bản phiếu (sửa sau phát hành tăng phiên bản)"),
                    PhatHanhLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm phát hành"),
                    HanThanhToan = table.Column<DateOnly>(type: "date", nullable: true, comment: "Hạn thanh toán"),
                    DaGuiLuc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Đã gửi lúc (người dùng tự đánh dấu)"),
                    KenhGui = table.Column<string>(type: "nvarchar(50)", maxLength: 50, nullable: true, comment: "Kênh gửi (tuỳ chọn)"),
                    TongTien = table.Column<decimal>(type: "decimal(19,4)", precision: 19, scale: 4, nullable: false, comment: "Tổng phải thu (= tổng các dòng)"),
                    ChiTietJson = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Các dòng phí đã snapshot (JSON)"),
                    LichSuJson = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Lịch sử phiên bản (JSON)"),
                    GhiChu = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Ghi chú"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng sở hữu bản ghi")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_PhieuThuTien", x => x.Id);
                    table.ForeignKey(
                        name: "FK_PhieuThuTien_KyThuTien_KyThuTienId",
                        column: x => x.KyThuTienId,
                        principalTable: "KyThuTien",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_PhieuThuTien_NguoiDung_NguoiDungId",
                        column: x => x.NguoiDungId,
                        principalTable: "NguoiDung",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_PhieuThuTien_NguoiThue_NguoiThueId",
                        column: x => x.NguoiThueId,
                        principalTable: "NguoiThue",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Phiếu thu tiền dịch vụ gửi người thuê (snapshot khi phát hành)");

            migrationBuilder.CreateTable(
                name: "CongToNhaThue",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    NhaChoThueId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Nhà"),
                    TangId = table.Column<Guid>(type: "uniqueidentifier", nullable: true, comment: "Tầng (NULL = khu chung / công tơ tổng)"),
                    LoaiCongTo = table.Column<byte>(type: "tinyint", nullable: false, comment: "Loại: 1=điện, 2=nước"),
                    Ten = table.Column<string>(type: "nvarchar(100)", maxLength: 100, nullable: false, comment: "Tên công tơ"),
                    DonViDo = table.Column<string>(type: "nvarchar(20)", maxLength: 20, nullable: false, comment: "Đơn vị đo (kWh, m³)"),
                    SoSeri = table.Column<string>(type: "nvarchar(100)", maxLength: 100, nullable: true, comment: "Số seri (tuỳ chọn)"),
                    SoChuSoLe = table.Column<byte>(type: "tinyint", nullable: false, comment: "Số chữ số thập phân của chỉ số (0–3)"),
                    GioiHanQuayVong = table.Column<decimal>(type: "decimal(18,3)", precision: 18, scale: 3, nullable: true, comment: "Giới hạn quay vòng (vd 99999.9), NULL = không quay vòng"),
                    CongToTongId = table.Column<Guid>(type: "uniqueidentifier", nullable: true, comment: "Công tơ tổng chứa công tơ này (NULL = không có)"),
                    DungTinhThu = table.Column<bool>(type: "bit", nullable: false, comment: "Dùng để tính tiền thu (công tơ tổng và con không cùng tính)"),
                    NgayLap = table.Column<DateOnly>(type: "date", nullable: true, comment: "Ngày lắp"),
                    NgayThao = table.Column<DateOnly>(type: "date", nullable: true, comment: "Ngày tháo"),
                    CongToTienDienId = table.Column<Guid>(type: "uniqueidentifier", nullable: true, comment: "Công tơ ở màn Tiền điện cũ đã chuyển sang (để đối chiếu, không tự gán)"),
                    ThuTu = table.Column<int>(type: "int", nullable: false, comment: "Thứ tự hiển thị"),
                    DaLuuTru = table.Column<bool>(type: "bit", nullable: false, comment: "Đã lưu trữ"),
                    GhiChu = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Ghi chú"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng sở hữu bản ghi")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_CongToNhaThue", x => x.Id);
                    table.ForeignKey(
                        name: "FK_CongToNhaThue_NguoiDung_NguoiDungId",
                        column: x => x.NguoiDungId,
                        principalTable: "NguoiDung",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_CongToNhaThue_NhaChoThue_NhaChoThueId",
                        column: x => x.NhaChoThueId,
                        principalTable: "NhaChoThue",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_CongToNhaThue_TangNhaThue_TangId",
                        column: x => x.TangId,
                        principalTable: "TangNhaThue",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Công tơ của nhà cho thuê (điện / nước), thuộc tầng hoặc khu chung");

            migrationBuilder.CreateTable(
                name: "PhamViThue",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    NguoiThueId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người thuê"),
                    NhaChoThueId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Nhà"),
                    TangId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Tầng"),
                    HieuLucTu = table.Column<DateOnly>(type: "date", nullable: false, comment: "Hiệu lực từ ngày"),
                    HieuLucDen = table.Column<DateOnly>(type: "date", nullable: true, comment: "Hiệu lực đến ngày (NULL = đang thuê)"),
                    SoNguoi = table.Column<int>(type: "int", nullable: false, comment: "Số người ở (phân bổ theo số người)"),
                    GhiChu = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Ghi chú"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng sở hữu bản ghi")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_PhamViThue", x => x.Id);
                    table.ForeignKey(
                        name: "FK_PhamViThue_NguoiDung_NguoiDungId",
                        column: x => x.NguoiDungId,
                        principalTable: "NguoiDung",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_PhamViThue_NguoiThue_NguoiThueId",
                        column: x => x.NguoiThueId,
                        principalTable: "NguoiThue",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_PhamViThue_NhaChoThue_NhaChoThueId",
                        column: x => x.NhaChoThueId,
                        principalTable: "NhaChoThue",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_PhamViThue_TangNhaThue_TangId",
                        column: x => x.TangId,
                        principalTable: "TangNhaThue",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Phạm vi thuê: người thuê dùng tầng nào, từ ngày nào đến ngày nào");

            migrationBuilder.CreateTable(
                name: "ChiSoCongToThue",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Khoá chính (UUID v7 do app sinh)"),
                    CongToId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Công tơ"),
                    NgayDocSo = table.Column<DateOnly>(type: "date", nullable: false, comment: "Ngày đọc số"),
                    LoaiChiSo = table.Column<byte>(type: "tinyint", nullable: false, comment: "Loại: 1=định kỳ, 2=bàn giao, 3=số đầu công tơ mới, 4=số cuối công tơ cũ (thay), 5=sau quay vòng"),
                    ChiSo = table.Column<decimal>(type: "decimal(18,3)", precision: 18, scale: 3, nullable: false, comment: "Giá trị chỉ số (decimal, không làm tròn)"),
                    TepTinId = table.Column<Guid>(type: "uniqueidentifier", nullable: true, comment: "Ảnh công tơ (tuỳ chọn)"),
                    GhiChu = table.Column<string>(type: "nvarchar(max)", nullable: true, comment: "Ghi chú"),
                    NgayTao = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm tạo (UTC)"),
                    NgayCapNhat = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false, comment: "Thời điểm sửa gần nhất (UTC) - dùng để đồng bộ"),
                    NgayXoa = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true, comment: "Thời điểm xoá mềm (UTC), NULL = chưa xoá"),
                    NguoiDungId = table.Column<Guid>(type: "uniqueidentifier", nullable: false, comment: "Người dùng sở hữu bản ghi")
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_ChiSoCongToThue", x => x.Id);
                    table.ForeignKey(
                        name: "FK_ChiSoCongToThue_CongToNhaThue_CongToId",
                        column: x => x.CongToId,
                        principalTable: "CongToNhaThue",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_ChiSoCongToThue_NguoiDung_NguoiDungId",
                        column: x => x.NguoiDungId,
                        principalTable: "NguoiDung",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                },
                comment: "Chỉ số công tơ nhà cho thuê");

            migrationBuilder.CreateIndex(
                name: "IX_ChiSoCongToThue_CongToId_NgayDocSo",
                table: "ChiSoCongToThue",
                columns: new[] { "CongToId", "NgayDocSo" });

            migrationBuilder.CreateIndex(
                name: "IX_ChiSoCongToThue_NguoiDungId_NgayCapNhat",
                table: "ChiSoCongToThue",
                columns: new[] { "NguoiDungId", "NgayCapNhat" });

            migrationBuilder.CreateIndex(
                name: "IX_CongToNhaThue_NguoiDungId_NgayCapNhat",
                table: "CongToNhaThue",
                columns: new[] { "NguoiDungId", "NgayCapNhat" });

            migrationBuilder.CreateIndex(
                name: "IX_CongToNhaThue_NhaChoThueId_ThuTu",
                table: "CongToNhaThue",
                columns: new[] { "NhaChoThueId", "ThuTu" });

            migrationBuilder.CreateIndex(
                name: "IX_CongToNhaThue_TangId",
                table: "CongToNhaThue",
                column: "TangId");

            migrationBuilder.CreateIndex(
                name: "IX_HoaDonDichVu_KyThuTienId_NhomPhi",
                table: "HoaDonDichVu",
                columns: new[] { "KyThuTienId", "NhomPhi" });

            migrationBuilder.CreateIndex(
                name: "IX_HoaDonDichVu_NguoiDungId_NgayCapNhat",
                table: "HoaDonDichVu",
                columns: new[] { "NguoiDungId", "NgayCapNhat" });

            migrationBuilder.CreateIndex(
                name: "IX_KyThuTien_NguoiDungId_NgayCapNhat",
                table: "KyThuTien",
                columns: new[] { "NguoiDungId", "NgayCapNhat" });

            migrationBuilder.CreateIndex(
                name: "IX_KyThuTien_NguoiDungId_NhaChoThueId_Ky",
                table: "KyThuTien",
                columns: new[] { "NguoiDungId", "NhaChoThueId", "Ky" },
                unique: true,
                filter: "[NgayXoa] IS NULL");

            migrationBuilder.CreateIndex(
                name: "IX_KyThuTien_NhaChoThueId",
                table: "KyThuTien",
                column: "NhaChoThueId");

            migrationBuilder.CreateIndex(
                name: "IX_MauPhiDichVu_NguoiDungId_NgayCapNhat",
                table: "MauPhiDichVu",
                columns: new[] { "NguoiDungId", "NgayCapNhat" });

            migrationBuilder.CreateIndex(
                name: "IX_MauPhiDichVu_NhaChoThueId_ThuTu",
                table: "MauPhiDichVu",
                columns: new[] { "NhaChoThueId", "ThuTu" });

            migrationBuilder.CreateIndex(
                name: "IX_NguoiThue_NguoiDungId_NgayCapNhat",
                table: "NguoiThue",
                columns: new[] { "NguoiDungId", "NgayCapNhat" });

            migrationBuilder.CreateIndex(
                name: "IX_NhaChoThue_NguoiDungId_NgayCapNhat",
                table: "NhaChoThue",
                columns: new[] { "NguoiDungId", "NgayCapNhat" });

            migrationBuilder.CreateIndex(
                name: "IX_NhaChoThue_NguoiDungId_ThuTu",
                table: "NhaChoThue",
                columns: new[] { "NguoiDungId", "ThuTu" });

            migrationBuilder.CreateIndex(
                name: "IX_PhamViThue_NguoiDungId_NgayCapNhat",
                table: "PhamViThue",
                columns: new[] { "NguoiDungId", "NgayCapNhat" });

            migrationBuilder.CreateIndex(
                name: "IX_PhamViThue_NguoiThueId",
                table: "PhamViThue",
                column: "NguoiThueId");

            migrationBuilder.CreateIndex(
                name: "IX_PhamViThue_NhaChoThueId_TangId_HieuLucTu",
                table: "PhamViThue",
                columns: new[] { "NhaChoThueId", "TangId", "HieuLucTu" });

            migrationBuilder.CreateIndex(
                name: "IX_PhamViThue_TangId",
                table: "PhamViThue",
                column: "TangId");

            migrationBuilder.CreateIndex(
                name: "IX_PhanBoThuChi_GiaoDichId",
                table: "PhanBoThuChi",
                column: "GiaoDichId");

            migrationBuilder.CreateIndex(
                name: "IX_PhanBoThuChi_KyThuTienId",
                table: "PhanBoThuChi",
                column: "KyThuTienId");

            migrationBuilder.CreateIndex(
                name: "IX_PhanBoThuChi_LoaiPhanBo_PhieuHoacHoaDonId",
                table: "PhanBoThuChi",
                columns: new[] { "LoaiPhanBo", "PhieuHoacHoaDonId" });

            migrationBuilder.CreateIndex(
                name: "IX_PhanBoThuChi_NguoiDungId_NgayCapNhat",
                table: "PhanBoThuChi",
                columns: new[] { "NguoiDungId", "NgayCapNhat" });

            migrationBuilder.CreateIndex(
                name: "IX_PhieuThuTien_KyThuTienId_NguoiThueId",
                table: "PhieuThuTien",
                columns: new[] { "KyThuTienId", "NguoiThueId" });

            migrationBuilder.CreateIndex(
                name: "IX_PhieuThuTien_NguoiDungId_NgayCapNhat",
                table: "PhieuThuTien",
                columns: new[] { "NguoiDungId", "NgayCapNhat" });

            migrationBuilder.CreateIndex(
                name: "IX_PhieuThuTien_NguoiThueId",
                table: "PhieuThuTien",
                column: "NguoiThueId");

            migrationBuilder.CreateIndex(
                name: "IX_TangNhaThue_NguoiDungId_NgayCapNhat",
                table: "TangNhaThue",
                columns: new[] { "NguoiDungId", "NgayCapNhat" });

            migrationBuilder.CreateIndex(
                name: "IX_TangNhaThue_NhaChoThueId_ThuTu",
                table: "TangNhaThue",
                columns: new[] { "NhaChoThueId", "ThuTu" });
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "ChiSoCongToThue");

            migrationBuilder.DropTable(
                name: "HoaDonDichVu");

            migrationBuilder.DropTable(
                name: "MauPhiDichVu");

            migrationBuilder.DropTable(
                name: "PhamViThue");

            migrationBuilder.DropTable(
                name: "PhanBoThuChi");

            migrationBuilder.DropTable(
                name: "PhieuThuTien");

            migrationBuilder.DropTable(
                name: "CongToNhaThue");

            migrationBuilder.DropTable(
                name: "KyThuTien");

            migrationBuilder.DropTable(
                name: "NguoiThue");

            migrationBuilder.DropTable(
                name: "TangNhaThue");

            migrationBuilder.DropTable(
                name: "NhaChoThue");
        }
    }
}
