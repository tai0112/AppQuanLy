namespace LHT.Application.Features.Permissions;

/// <summary>Dữ liệu seed: phân hệ, chức năng mặc định.</summary>
public static class PermissionCatalog
{
    public sealed record ModuleSeed(string Code, string Name, string Icon, int Order, OperationSeed[] Operations);
    public sealed record OperationSeed(string Code, string Name, string Route, string Icon, bool ForUser = true);

    public static readonly ModuleSeed[] Modules =
    [
        new("TAI_CHINH", "Tài chính", "account_balance_wallet", 1,
        [
            new(Perm.GiaoDich, "Giao dịch", "/transactions", "receipt_long"),
            new(Perm.TaiKhoan, "Tài khoản", "/accounts", "account_balance"),
            new(Perm.ThongKe, "Thống kê", "/stats", "pie_chart"),
            new(Perm.DanhMuc, "Danh mục", "/categories", "category"),
            new(Perm.DinhMuc, "Định mức", "/budgets", "speed"),
            new(Perm.HuTietKiem, "Hũ tiết kiệm", "/jars", "savings"),
            new(Perm.CongNo, "Công nợ", "/debts", "handshake"),
            new(Perm.TaiSanRong, "Tài sản ròng", "/net-worth", "account_balance"),
        ]),
        new("TIEN_ICH", "Tiện ích", "widgets", 2,
        [
            new(Perm.TienDien, "Tiền điện", "/electricity", "bolt"),
            new(Perm.NgayYeu, "Ngày yêu", "/love", "favorite"),
            new(Perm.ChuKy, "Chu kỳ", "/cycle", "water_drop"),
            new(Perm.NhacNho, "Nhắc nhở", "/reminders", "alarm"),
            new(Perm.DiCho, "Đi chợ", "/grocery", "shopping_basket"),
        ]),
        new("LICH_TRINH", "Lịch trình", "event", 3,
        [
            new(Perm.LichTrinh, "Lịch trình", "/schedule", "event"),
        ]),
        new("XA_HOI", "Xã hội", "people", 4,
        [
            new(Perm.BaiViet, "Bảng tin", "/feed", "dynamic_feed"),
            new(Perm.TinNhan, "Tin nhắn", "/chat", "chat"),
            new(Perm.BanBe, "Bạn bè", "/friends", "group"),
        ]),
        new("QUAN_TRI", "Quản trị", "admin_panel_settings", 9,
        [
            new(Perm.QuanTriVaiTro, "Vai trò & phân quyền", "/admin/roles", "admin_panel_settings", false),
            new(Perm.QuanTriNguoiDung, "Người dùng", "/admin/users", "manage_accounts", false),
            new(Perm.QuanTriChucNang, "Chức năng", "/admin/operations", "tune", false),
            new(Perm.QuanTriBaoCao, "Báo cáo vi phạm", "/admin/reports", "flag", false),
            new(Perm.QuanTriNhatKy, "Nhật ký hệ thống", "/admin/logs", "history", false),
            new(Perm.QuanTriGioiHan, "Giới hạn & lưu trữ: sửa ngưỡng, tạm dừng upload", "/admin/storage", "tune", false),
            new(Perm.QuanTriGiaThiTruong, "Nhập giá vàng, xăng dầu", "/admin/market", "price_change", false),
            new(Perm.QuanTriPhatHanhApp, "Phát hành bản cập nhật Android", "/admin/app-releases", "system_update", false),
            new(Perm.QuanTriChuoiDangBai, "Chuỗi đăng bài", "/admin/streaks", "local_fire_department", false),
            new(Perm.QuanTriDiCho, "Nguồn giá Đi chợ", "/admin/grocery", "storefront", false),
            new(Perm.QuanTriDiChoDuyetMien, "Đi chợ: duyệt miền website", "/admin/grocery", "verified_user", false),
            new(Perm.QuanTriDiChoVanHanh, "Đi chợ: vận hành lượt thu thập", "/admin/grocery", "play_circle", false),
            new(Perm.QuanTriDiChoCongBo, "Đi chợ: kích hoạt & công bố giá", "/admin/grocery", "publish", false),
            new(Perm.QuanTriDuLieuGiaoDichXem, "Dữ liệu người dùng: xem giao dịch", "/admin/data", "visibility", false),
            new(Perm.QuanTriDuLieuGiaoDichSua, "Dữ liệu người dùng: sửa giao dịch", "/admin/data", "edit", false),
            new(Perm.QuanTriDuLieuGiaoDichTao, "Dữ liệu người dùng: thêm giao dịch", "/admin/data", "add", false),
            new(Perm.QuanTriDuLieuGiaoDichXoa, "Dữ liệu người dùng: xoá giao dịch", "/admin/data", "delete", false),
            new(Perm.QuanTriDuLieuGiaoDichAnh, "Dữ liệu người dùng: xem ảnh giao dịch", "/admin/data", "image", false),
            new(Perm.QuanTriDuLieuNhatKy, "Dữ liệu người dùng: nhật ký truy cập", "/admin/data-audits", "policy", false),
            new(Perm.QuanTriDuLieuNganSachXem, "Dữ liệu người dùng: xem ngân sách", "/admin/data", "speed", false),
            new(Perm.QuanTriDuLieuHuXem, "Dữ liệu người dùng: xem hũ tiết kiệm", "/admin/data", "savings", false),
        ]),
    ];
}
