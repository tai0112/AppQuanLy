namespace LHT.Application.Features.Permissions;

/// <summary>Mã chức năng dùng trong code. Danh mục gốc được seed vào DB; admin có thể thêm/sửa/gán lại lúc chạy.</summary>
public static class Perm
{
    public const string GiaoDich = "TAI_CHINH.GIAO_DICH";
    public const string TaiKhoan = "TAI_CHINH.TAI_KHOAN";
    public const string ThongKe = "TAI_CHINH.THONG_KE";
    public const string DanhMuc = "TAI_CHINH.DANH_MUC";
    public const string DinhMuc = "TAI_CHINH.DINH_MUC";
    public const string HuTietKiem = "TAI_CHINH.HU_TIET_KIEM";
    public const string CongNo = "TAI_CHINH.CONG_NO";
    public const string TaiSanRong = "TAI_CHINH.TAI_SAN_RONG";
    public const string TienDien = "TIEN_ICH.TIEN_DIEN";
    public const string NgayYeu = "TIEN_ICH.NGAY_YEU";
    public const string ChuKy = "TIEN_ICH.CHU_KY";
    public const string NhacNho = "TIEN_ICH.NHAC_NHO";
    public const string DiCho = "TIEN_ICH.DI_CHO";
    public const string LichTrinh = "LICH_TRINH.LICH";
    public const string BanBe = "XA_HOI.BAN_BE";
    public const string TinNhan = "XA_HOI.TIN_NHAN";
    public const string BaiViet = "XA_HOI.BAI_VIET";
    public const string QuanTriVaiTro = "QUAN_TRI.VAI_TRO";
    public const string QuanTriNguoiDung = "QUAN_TRI.NGUOI_DUNG";
    public const string QuanTriChucNang = "QUAN_TRI.CHUC_NANG";
    public const string QuanTriBaoCao = "QUAN_TRI.BAO_CAO";
    public const string QuanTriNhatKy = "QUAN_TRI.NHAT_KY";
    public const string QuanTriGiaThiTruong = "QUAN_TRI.GIA_THI_TRUONG";
    public const string QuanTriPhatHanhApp = "QUAN_TRI.PHAT_HANH_APP";
    public const string QuanTriChuoiDangBai = "QUAN_TRI.CHUOI_DANG_BAI";
    public const string QuanTriDiCho = "QUAN_TRI.DI_CHO";
    /// <summary>P1: sửa ngưỡng vận hành, tạm dừng upload, xoá thật tệp chưa dùng. KHÔNG tự cấp (Perm.NotAutoGranted).</summary>
    public const string QuanTriGioiHan = "QUAN_TRI.GIOI_HAN";
    /// <summary>Đi chợ V3 — duyệt / thu hồi miền website (chính sách miền dùng chung).</summary>
    public const string QuanTriDiChoDuyetMien = "QUAN_TRI.DI_CHO_DUYET_MIEN";
    /// <summary>Đi chợ V3 — vận hành: chạy ngay, tạm dừng, huỷ lượt, bật / tắt thu thập.</summary>
    public const string QuanTriDiChoVanHanh = "QUAN_TRI.DI_CHO_VAN_HANH";
    /// <summary>Đi chợ V3 — công bố: kích hoạt / quay lại phiên bản, bật hiển thị giá, duyệt giá, nhập CSV.</summary>
    public const string QuanTriDiChoCongBo = "QUAN_TRI.DI_CHO_CONG_BO";

    // ----- Quản trị dữ liệu người dùng (web). KHÔNG tự cấp cho ADMIN hay USER: người sở hữu hệ thống gán qua vai trò riêng. -----
    /// <summary>Xem tổng hợp + giao dịch của một người dùng (kèm tìm chủ dữ liệu, mở phiên truy cập có lý do).</summary>
    public const string QuanTriDuLieuGiaoDichXem = "QUAN_TRI.DU_LIEU_GIAO_DICH_XEM";
    /// <summary>Sửa giao dịch thu / chi đơn giản của người dùng (cần cả quyền xem + cờ WebData:AdminWriteEnabled).</summary>
    public const string QuanTriDuLieuGiaoDichSua = "QUAN_TRI.DU_LIEU_GIAO_DICH_SUA";
    /// <summary>Thêm giao dịch thu / chi thay người dùng (cần quyền xem + phiên chế độ ghi + cờ WebData:AdminWriteEnabled).</summary>
    public const string QuanTriDuLieuGiaoDichTao = "QUAN_TRI.DU_LIEU_GIAO_DICH_TAO";
    /// <summary>Xoá mềm giao dịch thu / chi của người dùng (cần quyền xem + phiên chế độ ghi + cờ WebData:AdminWriteEnabled).</summary>
    public const string QuanTriDuLieuGiaoDichXoa = "QUAN_TRI.DU_LIEU_GIAO_DICH_XOA";
    /// <summary>Xem ảnh đính kèm giao dịch của người dùng (cần thêm quyền xem + phiên truy cập; mỗi lượt xem ảnh ghi nhật ký).</summary>
    public const string QuanTriDuLieuGiaoDichAnh = "QUAN_TRI.DU_LIEU_GIAO_DICH_ANH";
    /// <summary>Xem nhật ký truy cập dữ liệu người dùng (ai xem / sửa gì, lúc nào, lý do).</summary>
    public const string QuanTriDuLieuNhatKy = "QUAN_TRI.DU_LIEU_NHAT_KY";

    /// <summary>Xem định mức (ngân sách) của người dùng — quyền RIÊNG, không suy ra từ quyền xem giao dịch (cần thêm quyền xem + phiên truy cập).</summary>
    public const string QuanTriDuLieuNganSachXem = "QUAN_TRI.DU_LIEU_NGAN_SACH_XEM";
    /// <summary>Xem hũ tiết kiệm + lịch sử nạp / rút của người dùng — quyền RIÊNG (cần thêm quyền xem + phiên truy cập). Chỉ đọc.</summary>
    public const string QuanTriDuLieuHuXem = "QUAN_TRI.DU_LIEU_HU_XEM";

    /// <summary>Mã nhạy cảm: seeder không tự gán cho ADMIN (mặc định không ai có).</summary>
    public static readonly HashSet<string> NotAutoGranted =
        [QuanTriDuLieuGiaoDichXem, QuanTriDuLieuGiaoDichSua, QuanTriDuLieuGiaoDichTao, QuanTriDuLieuGiaoDichXoa, QuanTriDuLieuGiaoDichAnh, QuanTriDuLieuNhatKy,
         QuanTriDuLieuNganSachXem, QuanTriDuLieuHuXem, QuanTriGioiHan];

    /// <summary>Quyền ghi dữ liệu người dùng: có ít nhất một mã (kèm quyền xem) mới mở được phiên chế độ ghi.</summary>
    public static readonly string[] DataWriteCodes = [QuanTriDuLieuGiaoDichSua, QuanTriDuLieuGiaoDichTao, QuanTriDuLieuGiaoDichXoa];

    public const string RoleAdmin = "ADMIN";
    public const string RoleUser = "USER";
}
