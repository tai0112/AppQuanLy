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
    /// <summary>Đi chợ V3 — duyệt / thu hồi miền website (chính sách miền dùng chung).</summary>
    public const string QuanTriDiChoDuyetMien = "QUAN_TRI.DI_CHO_DUYET_MIEN";
    /// <summary>Đi chợ V3 — vận hành: chạy ngay, tạm dừng, huỷ lượt, bật / tắt thu thập.</summary>
    public const string QuanTriDiChoVanHanh = "QUAN_TRI.DI_CHO_VAN_HANH";
    /// <summary>Đi chợ V3 — công bố: kích hoạt / quay lại phiên bản, bật hiển thị giá, duyệt giá, nhập CSV.</summary>
    public const string QuanTriDiChoCongBo = "QUAN_TRI.DI_CHO_CONG_BO";

    public const string RoleAdmin = "ADMIN";
    public const string RoleUser = "USER";
}
