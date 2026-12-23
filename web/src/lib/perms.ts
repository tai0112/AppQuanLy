import type { NavIconName } from "@/components/shell/icons";

/** Mã quyền đã biết → mục điều hướng nội bộ. Chỉ ánh xạ mã đã biết (không dùng route tự do từ menu máy chủ). */
export const PERSONAL_CODES = ["TAI_CHINH.GIAO_DICH", "TAI_CHINH.TAI_KHOAN", "TAI_CHINH.DANH_MUC", "TAI_CHINH.THONG_KE", "TAI_CHINH.DINH_MUC", "TAI_CHINH.HU_TIET_KIEM"];
export const ADMIN_CODES = [
  "QUAN_TRI.NGUOI_DUNG",
  "QUAN_TRI.VAI_TRO",
  "QUAN_TRI.CHUC_NANG",
  "QUAN_TRI.NHAT_KY",
  "QUAN_TRI.GIOI_HAN",
  "QUAN_TRI.CHUOI_DANG_BAI",
  "QUAN_TRI.DU_LIEU_GIAO_DICH_XEM",
  "QUAN_TRI.DU_LIEU_NHAT_KY",
];

export interface NavItem {
  href: string;
  label: string;
  /** Cần một trong các mã (không có = ai vào được khu vực đều thấy). */
  codes?: string[];
  icon: NavIconName;
  /** Nhãn ngắn ở thanh điều hướng dưới (điện thoại). */
  short?: string;
}

export const personalNav: NavItem[] = [
  { href: "/app", label: "Tổng quan", codes: ["TAI_CHINH.GIAO_DICH"], icon: "home", short: "Trang chủ" },
  { href: "/app/transactions", label: "Giao dịch", codes: ["TAI_CHINH.GIAO_DICH"], icon: "list" },
  { href: "/app/analysis", label: "Phân tích", codes: ["TAI_CHINH.GIAO_DICH"], icon: "chart" },
  { href: "/app/accounts", label: "Tài khoản", codes: ["TAI_CHINH.TAI_KHOAN"], icon: "wallet" },
  { href: "/app/categories", label: "Danh mục", codes: ["TAI_CHINH.GIAO_DICH", "TAI_CHINH.DANH_MUC"], icon: "tag" },
];

/** Nhóm Kế hoạch: Ngân sách (định mức, TAI_CHINH.DINH_MUC) và Hũ tiết kiệm (TAI_CHINH.HU_TIET_KIEM) — ẩn khi thiếu quyền. */
export const planNav: NavItem[] = [
  { href: "/app/budgets", label: "Ngân sách", codes: ["TAI_CHINH.DINH_MUC"], icon: "target" },
  { href: "/app/jars", label: "Hũ tiết kiệm", codes: ["TAI_CHINH.HU_TIET_KIEM"], icon: "save" },
];

/** Lịch sử truy cập CÁ NHÂN (ai đã xem dữ liệu của tôi) — khác nhật ký quản trị. Thuộc khu cá nhân. */
export const personalHistory: NavItem = { href: "/app/history", label: "Lịch sử truy cập", codes: ADMIN_CODES, icon: "clock" };

export const adminNav: NavItem[] = [
  { href: "/admin", label: "Bảng điều khiển", icon: "grid" },
  { href: "/admin/finance", label: "Thu chi người dùng", codes: ["QUAN_TRI.DU_LIEU_GIAO_DICH_XEM"], icon: "users" },
  { href: "/admin/users", label: "Người dùng", codes: ["QUAN_TRI.NGUOI_DUNG", "QUAN_TRI.DU_LIEU_GIAO_DICH_XEM"], icon: "users" },
  { href: "/admin/roles", label: "Vai trò & phân quyền", codes: ["QUAN_TRI.VAI_TRO"], icon: "key" },
  { href: "/admin/operations", label: "Chức năng", codes: ["QUAN_TRI.VAI_TRO"], icon: "grid" },
  { href: "/admin/logs", label: "Nhật ký API", codes: ["QUAN_TRI.NHAT_KY"], icon: "log" },
  { href: "/admin/storage", label: "Giới hạn & lưu trữ", codes: ["QUAN_TRI.NHAT_KY"], icon: "grid" },
  { href: "/admin/data-audits", label: "Nhật ký truy cập dữ liệu", codes: ["QUAN_TRI.DU_LIEU_NHAT_KY"], icon: "shield" },
  { href: "/admin/streaks", label: "Chuỗi đăng bài", codes: ["QUAN_TRI.CHUOI_DANG_BAI"], icon: "spark" },
];

export const hasAny = (codes: readonly string[], needed?: readonly string[]) => !needed || needed.some((c) => codes.includes(c));

export interface NavGroup {
  key: "finance" | "plan" | "admin";
  title: string;
  items: NavItem[];
  /** Mục quản trị hệ thống phụ (vai trò, nhật ký API, chuỗi đăng bài …) — nhóm mở rộng được. */
  more?: NavItem[];
}

/**
 * Menu V4 theo quyền: Tài chính / Kế hoạch / Quản trị. Nhóm không còn mục nào bị ẩn (không hiện mục vô hiệu / trang trống).
 * Kế hoạch (Ngân sách, Hũ tiết kiệm) theo quyền định mức / hũ.
 */
export function buildNav(codes: readonly string[], plan: NavItem[] = planNav): NavGroup[] {
  const canApp = hasAny(codes, PERSONAL_CODES);
  const canAdmin = hasAny(codes, ADMIN_CODES);
  const finance = canApp ? personalNav.filter((n) => hasAny(codes, n.codes)) : [];
  const planItems = canApp ? plan.filter((n) => hasAny(codes, n.codes)) : [];
  const userFinance = adminNav.find((n) => n.href === "/admin/finance")!;
  const adminMain = [...(hasAny(codes, userFinance.codes) ? [userFinance] : []), ...(canApp && canAdmin ? [personalHistory] : [])];
  const more = canAdmin ? adminNav.filter((n) => n.href !== "/admin/finance" && hasAny(codes, n.codes)) : [];
  const groups: NavGroup[] = [
    { key: "finance", title: "Tài chính", items: finance },
    { key: "plan", title: "Kế hoạch", items: planItems },
    { key: "admin", title: "Quản trị", items: adminMain, more },
  ];
  return groups.filter((g) => g.items.length || g.more?.length);
}

/** Thanh dưới (≤ 620 px): Trang chủ, Giao dịch, Phân tích, Tài khoản theo quyền + Menu. */
export function bottomNav(codes: readonly string[]): NavItem[] {
  if (!hasAny(codes, PERSONAL_CODES)) return [];
  return personalNav.filter((n) => n.href !== "/app/categories" && hasAny(codes, n.codes));
}

/**
 * Trang đầu của khu cá nhân theo quyền: mục đầu tiên được phép trong Tài chính → Kế hoạch. Tài khoản chỉ có quyền thống kê không có trang riêng.
 * Người chỉ có quyền Định mức / Hũ (không có Giao dịch) vào thẳng Ngân sách / Hũ thay vì Tổng quan (cần quyền Giao dịch).
 */
export function personalHome(codes: readonly string[]): string {
  const first = [...personalNav, ...planNav].find((n) => hasAny(codes, n.codes));
  return first?.href ?? (hasAny(codes, ADMIN_CODES) ? "/admin" : "/no-access");
}
