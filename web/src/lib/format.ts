/** Định dạng tiền từ CHUỖI thập phân (API trả chuỗi để không mất chính xác với số lớn). */
export interface CurrencyInfo {
  code: string;
  symbol: string;
  decimals: number;
  symbolBefore: boolean;
}

const fallback: Record<string, CurrencyInfo> = {
  VND: { code: "VND", symbol: "₫", decimals: 0, symbolBefore: false },
  USD: { code: "USD", symbol: "$", decimals: 2, symbolBefore: true },
};

export function currencyInfo(code: string, list?: CurrencyInfo[]): CurrencyInfo {
  return list?.find((c) => c.code === code) ?? fallback[code] ?? { code, symbol: code, decimals: 2, symbolBefore: false };
}

/** "1234567.5" → "1.234.567,5 ₫" (vi-VN). Không chuyển qua number khi chuỗi dài (giữ chính xác). */
export function formatMoney(value: string | null | undefined, cur: CurrencyInfo, opts: { sign?: boolean } = {}): string {
  if (value === null || value === undefined || value === "") return "—";
  const neg = value.trim().startsWith("-");
  const abs = value.trim().replace(/^[-+]/, "");
  const [intPart = "0", frac = ""] = abs.split(".");
  const grouped = intPart.replace(/^0+(?=\d)/, "").replace(/\B(?=(\d{3})+(?!\d))/g, ".");
  const decimals = Math.max(0, Math.min(4, cur.decimals));
  // Giữ phần lẻ khác 0 (không làm tròn mất tiền), tối thiểu đủ số lẻ của tiền tệ
  let f = frac.slice(0, 4).replace(/0+$/, "");
  if (f.length < decimals) f = f.padEnd(decimals, "0");
  const num = f ? `${grouped},${f}` : grouped;
  const sign = neg ? "−" : opts.sign ? "+" : "";
  return cur.symbolBefore ? `${sign}${cur.symbol}${num}` : `${sign}${num} ${cur.symbol}`;
}

/** Chuỗi nhập (vd "120.000" hoặc "120000,5") → chuỗi thập phân chuẩn "120000.5"; null nếu không hợp lệ. */
export function parseMoneyInput(input: string, decimals: number): string | null {
  const s = input.trim().replace(/\s/g, "");
  if (!s) return null;
  let norm: string;
  if (decimals === 0) norm = s.replace(/[.,]/g, "");
  else {
    const lastSep = Math.max(s.lastIndexOf(","), s.lastIndexOf("."));
    const tail = lastSep >= 0 ? s.slice(lastSep + 1) : "";
    norm = lastSep >= 0 && tail.length <= decimals ? s.slice(0, lastSep).replace(/[.,]/g, "") + "." + tail : s.replace(/[.,]/g, "");
  }
  if (!/^\d{1,15}(\.\d{1,4})?$/.test(norm)) return null;
  return norm.replace(/^0+(?=\d)/, "");
}

export function userTimeZone(): string {
  try {
    return Intl.DateTimeFormat().resolvedOptions().timeZone || "Asia/Ho_Chi_Minh";
  } catch {
    return "Asia/Ho_Chi_Minh";
  }
}

export function formatDateTime(iso: string, tz = userTimeZone()): string {
  return new Intl.DateTimeFormat("vi-VN", { timeZone: tz, day: "2-digit", month: "2-digit", year: "numeric", hour: "2-digit", minute: "2-digit" }).format(new Date(iso));
}

export function formatDate(iso: string, tz = userTimeZone()): string {
  return new Intl.DateTimeFormat("vi-VN", { timeZone: tz, day: "2-digit", month: "2-digit", year: "numeric" }).format(new Date(iso));
}

/** Giá trị cho <input type="datetime-local"> theo giờ máy người dùng. */
export function toLocalInput(iso: string): string {
  const d = new Date(iso);
  const p = (n: number) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}T${p(d.getHours())}:${p(d.getMinutes())}`;
}

export function fromLocalInput(v: string): string {
  return new Date(v).toISOString();
}

/**
 * Số gọn cho nhãn biểu đồ: "1,25 tỷ ₫", "12,3 tr ₫", "450 k ₫". Đơn vị luôn đi kèm; số đầy đủ có trong bảng số liệu / aria-label.
 * Chỉ dùng để hiển thị (đã chuyển sang number) — không dùng để tính tiền.
 */
export function formatCompact(value: string | number, cur: CurrencyInfo): string {
  const n = typeof value === "number" ? value : Number(value);
  if (!Number.isFinite(n)) return "—";
  const abs = Math.abs(n);
  const units: [number, string][] = [
    [1e9, " tỷ"],
    [1e6, " tr"],
    [1e3, " k"],
  ];
  const fmt = (x: number, d: number) => x.toLocaleString("vi-VN", { maximumFractionDigits: d });
  let num = fmt(abs, cur.decimals > 0 && abs < 1000 ? 2 : 0);
  for (const [k, u] of units)
    if (abs >= k) {
      const v = abs / k;
      num = fmt(v, v >= 100 ? 0 : v >= 10 ? 1 : 2) + u;
      break;
    }
  const sign = n < 0 ? "−" : "";
  return cur.symbolBefore ? `${sign}${cur.symbol}${num}` : `${sign}${num} ${cur.symbol}`;
}
