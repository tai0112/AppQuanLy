import { ADMIN_CODES } from "../../lib/perms";

/**
 * Danh sách TƯỜNG MINH các API mà trình duyệt được gọi qua /bff/api/... Mỗi mục: phương thức, mẫu đường dẫn (sau /api/v1),
 * quyền cần có (một trong các mã — kiểm tra ở BFF, API .NET kiểm tra lại), tham số truy vấn và trường body được phép.
 * Không có trong danh sách → 404. Trường lạ trong body → 400. Không nhận URL upstream hay Authorization từ trình duyệt.
 */
export interface BffRoute {
  method: "GET" | "POST" | "PUT" | "PATCH" | "DELETE";
  pattern: string;
  perms?: string[];
  query?: string[];
  body?: string[];
  /** Gửi kèm header X-Data-Access-Id (quản trị dữ liệu người dùng). */
  accessHeader?: boolean;
  /** Phản hồi nhị phân (ảnh) thay vì JSON — BFF chỉ chuyển tiếp kiểu ảnh raster đã biết, không cho lưu đệm. */
  binary?: boolean;
}

export const P = {
  giaoDich: "TAI_CHINH.GIAO_DICH",
  taiKhoan: "TAI_CHINH.TAI_KHOAN",
  danhMuc: "TAI_CHINH.DANH_MUC",
  thongKe: "TAI_CHINH.THONG_KE",
  dinhMuc: "TAI_CHINH.DINH_MUC",
  huTietKiem: "TAI_CHINH.HU_TIET_KIEM",
  vaiTro: "QUAN_TRI.VAI_TRO",
  nguoiDung: "QUAN_TRI.NGUOI_DUNG",
  chucNang: "QUAN_TRI.CHUC_NANG",
  nhatKy: "QUAN_TRI.NHAT_KY",
  chuoi: "QUAN_TRI.CHUOI_DANG_BAI",
  gioiHan: "QUAN_TRI.GIOI_HAN",
  duLieuXem: "QUAN_TRI.DU_LIEU_GIAO_DICH_XEM",
  duLieuSua: "QUAN_TRI.DU_LIEU_GIAO_DICH_SUA",
  duLieuTao: "QUAN_TRI.DU_LIEU_GIAO_DICH_TAO",
  duLieuXoa: "QUAN_TRI.DU_LIEU_GIAO_DICH_XOA",
  duLieuAnh: "QUAN_TRI.DU_LIEU_GIAO_DICH_ANH",
  duLieuNhatKy: "QUAN_TRI.DU_LIEU_NHAT_KY",
  duLieuNganSach: "QUAN_TRI.DU_LIEU_NGAN_SACH_XEM",
  duLieuHu: "QUAN_TRI.DU_LIEU_HU_XEM",
} as const;

const range = ["from", "toExclusive", "tz"];
const txQuery = ["from", "toExclusive", "allTime", "type", "accountId", "categoryId", "categoryGroup", "hasImages", "excludeTransfers", "q", "page", "pageSize", "tz"];
const trendQuery = ["end", "count", "tz"];
const txBody = ["type", "amount", "accountId", "categoryId", "occurredAt", "note"];
const data = "/admin/data/users/:userId";
const budgetBody = ["name", "scope", "refId", "period", "limitAmount", "warnPercent"];
const jarBody = ["name", "targetAmount", "deadline", "note", "color", "icon"];

export const routes: BffRoute[] = [
  // ---- Cá nhân
  { method: "GET", pattern: "/me" },
  { method: "GET", pattern: "/me/web-features" },
  { method: "GET", pattern: "/me/finance/summary", perms: [P.giaoDich], query: range },
  { method: "GET", pattern: "/me/finance/trends", perms: [P.giaoDich], query: trendQuery },
  { method: "GET", pattern: "/me/finance/breakdown", perms: [P.giaoDich], query: range },
  { method: "GET", pattern: "/me/finance/lookups", perms: [P.giaoDich] },
  { method: "GET", pattern: "/me/finance/accounts", perms: [P.taiKhoan], query: ["tz"] },
  { method: "GET", pattern: "/me/transactions", perms: [P.giaoDich], query: txQuery },
  { method: "GET", pattern: "/me/transactions/:id", perms: [P.giaoDich] },
  { method: "GET", pattern: "/me/transactions/:id/images", perms: [P.giaoDich] },
  { method: "GET", pattern: "/me/transactions/:id/images/:attachmentId", perms: [P.giaoDich], binary: true },
  { method: "POST", pattern: "/me/transactions", perms: [P.giaoDich], body: ["id", ...txBody] },
  { method: "PATCH", pattern: "/me/transactions/:id", perms: [P.giaoDich], body: ["version", ...txBody] },
  { method: "DELETE", pattern: "/me/transactions/:id", perms: [P.giaoDich], query: ["version"] },
  { method: "GET", pattern: "/me/data-audits", perms: ADMIN_CODES, query: ["page", "pageSize"] },
  // Kế hoạch (đợt C): định mức + hũ. Không có trường số dư hũ — số dư chỉ đổi qua nạp / rút.
  { method: "GET", pattern: "/me/finance/budgets", perms: [P.dinhMuc], query: ["at", "tz"] },
  // Ngày bắt đầu kỳ + tiền tệ cho màn Kế hoạch theo quyền RIÊNG (không cần / không suy ra quyền Giao dịch)
  { method: "GET", pattern: "/me/finance/budgets/lookups", perms: [P.dinhMuc] },
  { method: "GET", pattern: "/me/jars/lookups", perms: [P.huTietKiem] },
  { method: "POST", pattern: "/me/budgets", perms: [P.dinhMuc], body: ["id", ...budgetBody] },
  { method: "PATCH", pattern: "/me/budgets/:id", perms: [P.dinhMuc], body: ["version", ...budgetBody, "isActive"] },
  { method: "GET", pattern: "/me/jars", perms: [P.huTietKiem] },
  { method: "GET", pattern: "/me/jars/:id/ledger", perms: [P.huTietKiem] },
  { method: "POST", pattern: "/me/jars", perms: [P.huTietKiem], body: ["id", "currencyCode", ...jarBody] },
  { method: "PATCH", pattern: "/me/jars/:id", perms: [P.huTietKiem], body: ["version", ...jarBody, "isClosed"] },
  { method: "POST", pattern: "/me/jars/:id/moves", perms: [P.huTietKiem], body: ["id", "kind", "amount", "accountId", "note"] },

  // ---- Quản trị dữ liệu người dùng
  { method: "GET", pattern: "/admin/data/capabilities" },
  { method: "GET", pattern: "/admin/data/owners", perms: [P.duLieuXem], query: ["q"] },
  { method: "GET", pattern: data, perms: [P.duLieuXem] },
  { method: "POST", pattern: `${data}/access`, perms: [P.duLieuXem], body: ["reason", "mode", "module"] },
  { method: "DELETE", pattern: `${data}/access/:accessId` },
  { method: "GET", pattern: `${data}/finance/summary`, perms: [P.duLieuXem], query: range, accessHeader: true },
  { method: "GET", pattern: `${data}/finance/trends`, perms: [P.duLieuXem], query: trendQuery, accessHeader: true },
  { method: "GET", pattern: `${data}/finance/breakdown`, perms: [P.duLieuXem], query: range, accessHeader: true },
  { method: "GET", pattern: `${data}/finance/lookups`, perms: [P.duLieuXem], accessHeader: true },
  // Tab nào có dữ liệu (đếm; định mức / hũ chỉ khi có quyền riêng — API quyết định)
  { method: "GET", pattern: `${data}/finance/availability`, perms: [P.duLieuXem], accessHeader: true },
  // Kế hoạch của người dùng: CHỈ ĐỌC, quyền riêng (không suy ra từ quyền xem giao dịch; API kiểm tra thêm quyền xem + phiên)
  { method: "GET", pattern: `${data}/finance/budgets`, perms: [P.duLieuNganSach], query: ["at", "tz"], accessHeader: true },
  { method: "GET", pattern: `${data}/jars`, perms: [P.duLieuHu], accessHeader: true },
  { method: "GET", pattern: `${data}/jars/:jarId/ledger`, perms: [P.duLieuHu], accessHeader: true },
  { method: "GET", pattern: `${data}/transactions`, perms: [P.duLieuXem], query: txQuery, accessHeader: true },
  { method: "GET", pattern: `${data}/transactions/:id`, perms: [P.duLieuXem], accessHeader: true },
  { method: "GET", pattern: `${data}/transactions/:id/images`, perms: [P.duLieuAnh], accessHeader: true },
  { method: "GET", pattern: `${data}/transactions/:id/images/:attachmentId`, perms: [P.duLieuAnh], accessHeader: true, binary: true },
  { method: "POST", pattern: `${data}/transactions`, perms: [P.duLieuTao], body: ["id", ...txBody, "reason"], accessHeader: true },
  { method: "PATCH", pattern: `${data}/transactions/:id`, perms: [P.duLieuSua], body: ["version", ...txBody, "reason"], accessHeader: true },
  // Lý do xoá đi trong BODY (không đưa lên URL / nhật ký truy cập)
  { method: "DELETE", pattern: `${data}/transactions/:id`, perms: [P.duLieuXoa], body: ["version", "reason"], accessHeader: true },
  { method: "GET", pattern: "/admin/data/audits", perms: [P.duLieuNhatKy], query: ["ownerId", "actorId", "page", "pageSize"] },

  // ---- Quản trị hệ thống (API sẵn có)
  { method: "GET", pattern: "/admin/users/paged", perms: [P.nguoiDung], query: ["q", "page", "pageSize"] },
  { method: "POST", pattern: "/admin/users", perms: [P.nguoiDung], body: ["email", "username", "displayName", "password", "roleIds"] },
  { method: "POST", pattern: "/admin/users/:id/lock", perms: [P.nguoiDung], body: ["locked"] },
  { method: "POST", pattern: "/admin/users/:id/password", perms: [P.nguoiDung], body: ["newPassword"] },
  { method: "PUT", pattern: "/admin/users/:id/roles", perms: [P.nguoiDung], body: ["ids"] },
  { method: "GET", pattern: "/admin/roles", perms: [P.vaiTro] },
  { method: "POST", pattern: "/admin/roles", perms: [P.vaiTro], body: ["code", "name", "description", "isActive", "isDefault"] },
  { method: "PUT", pattern: "/admin/roles/:id", perms: [P.vaiTro], body: ["code", "name", "description", "isActive", "isDefault"] },
  { method: "DELETE", pattern: "/admin/roles/:id", perms: [P.vaiTro] },
  { method: "PUT", pattern: "/admin/roles/:id/operations", perms: [P.vaiTro], body: ["ids"] },
  { method: "GET", pattern: "/admin/modules", perms: [P.vaiTro] },
  { method: "GET", pattern: "/admin/operations", perms: [P.vaiTro] },
  { method: "POST", pattern: "/admin/operations", perms: [P.chucNang], body: ["moduleId", "parentId", "code", "name", "route", "icon", "sortOrder", "isShow"] },
  { method: "PUT", pattern: "/admin/operations/:id", perms: [P.chucNang], body: ["moduleId", "parentId", "code", "name", "route", "icon", "sortOrder", "isShow"] },
  { method: "GET", pattern: "/admin/logs", perms: [P.nhatKy], query: ["page", "pageSize", "search", "method", "statusCode", "onlyErrors", "fromDate", "toDate"] },
  { method: "GET", pattern: "/admin/logs/stats", perms: [P.nhatKy] },
  { method: "GET", pattern: "/admin/logs/:id", perms: [P.nhatKy] },
  // ---- Giới hạn & lưu trữ (P1): xem = Nhật ký hệ thống; sửa = cần THÊM QUAN_TRI.GIOI_HAN (không tự cấp cho ADMIN)
  { method: "GET", pattern: "/admin/ops/storage", perms: [P.nhatKy], query: ["top"] },
  { method: "GET", pattern: "/admin/ops/rejections", perms: [P.nhatKy], query: ["days"] },
  { method: "GET", pattern: "/admin/ops/limits", perms: [P.nhatKy] },
  { method: "GET", pattern: "/admin/ops/audits", perms: [P.nhatKy], query: ["limit"] },
  { method: "PUT", pattern: "/admin/ops/limits", perms: [P.gioiHan], body: ["key", "value", "reason"] },
  { method: "POST", pattern: "/admin/ops/limits/reset", perms: [P.gioiHan], body: ["key", "reason"] },
  { method: "POST", pattern: "/admin/ops/uploads/pause", perms: [P.gioiHan], body: ["minutes", "reason"] },
  { method: "POST", pattern: "/admin/ops/uploads/resume", perms: [P.gioiHan], body: ["reason"] },
  { method: "GET", pattern: "/admin/streaks", perms: [P.chuoi], query: ["q", "page", "pageSize"] },
  { method: "GET", pattern: "/admin/streaks/audits", perms: [P.chuoi] },
  { method: "GET", pattern: "/admin/streaks/:userId", perms: [P.chuoi] },
];

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export interface RouteMatch {
  route: BffRoute;
  params: Record<string, string>;
}

/** Khớp đường dẫn với danh sách. Tham số :xxx phải là UUID. Mẫu tĩnh được ưu tiên hơn mẫu có tham số. */
export function matchRoute(method: string, segments: string[]): RouteMatch | null {
  if (segments.some((s) => !s || s === "." || s === ".." || s.length > 100)) return null;
  const candidates = routes
    .filter((r) => r.method === method)
    .map((r) => ({ r, parts: r.pattern.split("/").filter(Boolean) }))
    .filter((x) => x.parts.length === segments.length)
    .sort((a, b) => a.parts.filter((p) => p.startsWith(":")).length - b.parts.filter((p) => p.startsWith(":")).length);
  for (const { r, parts } of candidates) {
    const params: Record<string, string> = {};
    let ok = true;
    for (let i = 0; i < parts.length; i++) {
      const p = parts[i]!;
      const s = segments[i]!;
      if (p.startsWith(":")) {
        if (!UUID.test(s)) {
          ok = false;
          break;
        }
        params[p.slice(1)] = s.toLowerCase();
      } else if (p !== s) {
        ok = false;
        break;
      }
    }
    if (ok) return { route: r, params };
  }
  return null;
}

/** Đường dẫn upstream dựng lại từ mẫu + tham số đã kiểm tra (không dùng nguyên chuỗi trình duyệt gửi). */
export function buildPath(route: BffRoute, params: Record<string, string>): string {
  return route.pattern.replace(/:([a-zA-Z]+)/g, (_, k: string) => encodeURIComponent(params[k] ?? ""));
}

/** Chỉ giữ tham số truy vấn được phép (giá trị tối đa 200 ký tự, mỗi khoá một giá trị). */
export function filterQuery(route: BffRoute, input: URLSearchParams): URLSearchParams {
  const out = new URLSearchParams();
  for (const k of route.query ?? []) {
    const v = input.get(k);
    if (v !== null && v.length <= 200) out.set(k, v);
  }
  return out;
}

/** Body: chỉ object phẳng chứa trường được phép; trường lạ (vd ownerId, actorId, userId) → lỗi. */
export function checkBody(route: BffRoute, body: unknown): { ok: true; value: Record<string, unknown> | undefined } | { ok: false; field?: string } {
  if (!route.body) return body === undefined || body === null ? { ok: true, value: undefined } : { ok: false };
  if (typeof body !== "object" || body === null || Array.isArray(body)) return { ok: false };
  const allowed = new Set(route.body);
  for (const k of Object.keys(body)) if (!allowed.has(k)) return { ok: false, field: k };
  return { ok: true, value: body as Record<string, unknown> };
}

export function hasAnyPerm(codes: readonly string[], needed?: string[]): boolean {
  return !needed || needed.length === 0 || needed.some((c) => codes.includes(c));
}
