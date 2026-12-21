import { currentPeriodKey, isPeriodKey, periodOf } from "./period";

/** Phạm vi thời gian của danh sách giao dịch. "all" = toàn bộ lịch sử (không giới hạn ngày ở cả client và server). */
export type PeriodSel = { kind: "all" } | { kind: "month"; key: string } | { kind: "year"; year: number } | { kind: "range"; from: string; to: string };

export type CategoryGroup = "uncategorized" | "other";

export interface TxnFilters {
  period: PeriodSel;
  type?: number;
  accountId?: string;
  categoryId?: string;
  /** Lát "Chưa phân loại" / "Khác" của biểu đồ cơ cấu chi (cùng kỳ). */
  group?: CategoryGroup;
  hasImages?: boolean;
  /** Chỉ thu và chi (bỏ chuyển khoản nội bộ) — mở từ "Còn lại" / "Tỷ lệ tiền còn lại". */
  noTransfers?: boolean;
  /**
   * Mở từ một định mức: tổng Chi hiển thị theo quy tắc hạn mức (chỉ phần quy đổi được, khớp "Đã chi" của thẻ); khoản thiếu tỷ giá vẫn liệt kê,
   * gắn nhãn riêng. Không đổi kết quả lọc.
   */
  budget?: boolean;
}

export const ALL_TIME: TxnFilters = { period: { kind: "all" } };

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const DAY = /^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$/;

export function encodePeriod(p: PeriodSel): string {
  switch (p.kind) {
    case "all":
      return "all";
    case "month":
      return p.key;
    case "year":
      return String(p.year);
    case "range":
      return `${p.from}_${p.to}`;
  }
}

export function decodePeriod(v: string | null | undefined): PeriodSel | null {
  if (!v) return null;
  if (v === "all") return { kind: "all" };
  if (isPeriodKey(v)) return { kind: "month", key: v };
  if (/^\d{4}$/.test(v)) {
    const year = Number(v);
    return year >= 2000 && year <= 2100 ? { kind: "year", year } : null;
  }
  const [from, to] = String(v).split("_");
  if (from && to && DAY.test(from) && DAY.test(to) && from <= to) return { kind: "range", from, to };
  return null;
}

/** Bộ lọc → query trên URL (không gồm từ khoá tìm kiếm). */
export function filtersToSearch(f: TxnFilters): URLSearchParams {
  const q = new URLSearchParams();
  q.set("p", encodePeriod(f.period));
  if (f.type) q.set("type", String(f.type));
  if (f.accountId) q.set("account", f.accountId);
  if (f.categoryId) q.set("category", f.categoryId);
  if (f.group) q.set("group", f.group);
  if (f.hasImages) q.set("img", "1");
  if (f.noTransfers) q.set("nt", "1");
  if (f.budget) q.set("bud", "1");
  return q;
}

/** URL → bộ lọc; giá trị lạ bị bỏ qua. Nhận cả tham số cũ "m" (tháng). */
export function filtersFromSearch(sp: URLSearchParams, fallback: PeriodSel): TxnFilters {
  const t = Number(sp.get("type"));
  const a = sp.get("account");
  const c = sp.get("category");
  const g = sp.get("group");
  return {
    period: decodePeriod(sp.get("p")) ?? decodePeriod(sp.get("m")) ?? fallback,
    type: [1, 2, 3].includes(t) ? t : undefined,
    accountId: a && UUID.test(a) ? a : undefined,
    categoryId: c && UUID.test(c) ? c : undefined,
    group: g === "uncategorized" || g === "other" ? g : undefined,
    hasImages: sp.get("img") === "1" || undefined,
    noTransfers: sp.get("nt") === "1" || undefined,
    budget: sp.get("bud") === "1" || undefined,
  };
}

const localDay = (s: string) => {
  const [y, m, d] = s.split("-").map(Number) as [number, number, number];
  return new Date(y, m - 1, d);
};

/** Khoảng thời gian thực [from, to) theo giờ máy người dùng + ngày bắt đầu kỳ. "all" → allTime, không có from / to. */
export function resolvePeriod(p: PeriodSel, startDay: number): { from?: Date; to?: Date; allTime: boolean; label: string } {
  switch (p.kind) {
    case "all":
      return { allTime: true, label: "Tất cả thời gian" };
    case "month": {
      const r = periodOf(p.key, startDay);
      return { from: r.from, to: r.toExclusive, allTime: false, label: r.label };
    }
    case "year": {
      const a = periodOf(`${p.year}-01`, startDay);
      const b = periodOf(`${p.year + 1}-01`, startDay);
      return { from: a.from, to: b.from, allTime: false, label: `Năm ${p.year}` };
    }
    case "range": {
      const from = localDay(p.from);
      const end = localDay(p.to);
      const to = new Date(end.getFullYear(), end.getMonth(), end.getDate() + 1);
      return { from, to, allTime: false, label: `${from.toLocaleDateString("vi-VN")} – ${end.toLocaleDateString("vi-VN")}` };
    }
  }
}

export const monthPeriod = (startDay: number): PeriodSel => ({ kind: "month", key: currentPeriodKey(startDay) });

/** Có bộ lọc nào khác "toàn bộ lịch sử, mọi loại / nguồn / danh mục" không. */
export const isFiltered = (f: TxnFilters) => f.period.kind !== "all" || !!(f.type || f.accountId || f.categoryId || f.group || f.hasImages || f.noTransfers);

export const filtersKey = (f: TxnFilters) => filtersToSearch(f).toString();
