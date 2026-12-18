import type { NavIconName } from "@/components/shell/icons";

/** Mã quyền đã biết → mục điều hướng nội bộ. Chỉ ánh xạ mã đã biết (không dùng route tự do từ menu máy chủ). */
export const PERSONAL_CODES = ["TAI_CHINH.GIAO_DICH", "TAI_CHINH.TAI_KHOAN", "TAI_CHINH.DANH_MUC", "TAI_CHINH.THONG_KE"];
export const ADMIN_CODES = [
  "QUAN_TRI.NGUOI_DUNG",
  "QUAN_TRI.VAI_TRO",
  "QUAN_TRI.CHUC_NANG",
  "QUAN_TRI.NHAT_KY",
  "QUAN_TRI.CHUOI_DANG_BAI",
  "QUAN_TRI.DU_LIEU_GIAO_DICH_XEM",
  "QUAN_TRI.DU_LIEU_NHAT_KY",
];

export interface NavItem {
  href: string;
  label: string;
  codes?: string[];
  icon: NavIconName;
}

export const personalNav: NavItem[] = [
  { href: "/app", label: "Tổng quan", codes: ["TAI_CHINH.GIAO_DICH"], icon: "home" },
  { href: "/app/transactions", label: "Lịch sử thu chi", codes: ["TAI_CHINH.GIAO_DICH"], icon: "list" },
  { href: "/app/accounts", label: "Nguồn tiền", codes: ["TAI_CHINH.TAI_KHOAN"], icon: "wallet" },
  { href: "/app/categories", label: "Danh mục", codes: ["TAI_CHINH.GIAO_DICH", "TAI_CHINH.DANH_MUC"], icon: "tag" },
  { href: "/app/history", label: "Lịch sử truy cập", icon: "clock" },
];

export const adminNav: NavItem[] = [
  { href: "/admin", label: "Bảng điều khiển", icon: "home" },
  { href: "/admin/finance", label: "Thu chi người dùng", codes: ["QUAN_TRI.DU_LIEU_GIAO_DICH_XEM"], icon: "coins" },
  { href: "/admin/users", label: "Người dùng", codes: ["QUAN_TRI.NGUOI_DUNG", "QUAN_TRI.DU_LIEU_GIAO_DICH_XEM"], icon: "users" },
  { href: "/admin/roles", label: "Vai trò & phân quyền", codes: ["QUAN_TRI.VAI_TRO"], icon: "key" },
  { href: "/admin/operations", label: "Chức năng", codes: ["QUAN_TRI.VAI_TRO"], icon: "grid" },
  { href: "/admin/logs", label: "Nhật ký API", codes: ["QUAN_TRI.NHAT_KY"], icon: "log" },
  { href: "/admin/data-audits", label: "Nhật ký truy cập dữ liệu", codes: ["QUAN_TRI.DU_LIEU_NHAT_KY"], icon: "shield" },
  { href: "/admin/streaks", label: "Chuỗi đăng bài", codes: ["QUAN_TRI.CHUOI_DANG_BAI"], icon: "spark" },
];

export const hasAny = (codes: readonly string[], needed?: readonly string[]) => !needed || needed.some((c) => codes.includes(c));
