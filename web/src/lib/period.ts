/**
 * Kỳ tài chính theo tháng với ngày bắt đầu cấu hình (giống app: monthRange trong logic.dart), tính theo giờ máy người dùng.
 * key "YYYY-MM" = tháng chứa ngày bắt đầu kỳ.
 */
export interface Period {
  key: string;
  from: Date;
  toExclusive: Date;
  label: string;
}

export function periodOf(key: string, startDay: number): Period {
  const [y, m] = key.split("-").map(Number) as [number, number];
  const sd = Math.min(Math.max(startDay || 1, 1), 28);
  const from = new Date(y, m - 1, sd);
  const toExclusive = new Date(y, m, sd);
  const label = sd === 1 ? `Tháng ${m}/${y}` : `${sd}/${m}/${y} – ${new Date(toExclusive.getTime() - 86_400_000).toLocaleDateString("vi-VN")}`;
  return { key, from, toExclusive, label };
}

export function currentPeriodKey(startDay: number, now = new Date()): string {
  const sd = Math.min(Math.max(startDay || 1, 1), 28);
  let y = now.getFullYear();
  let m = now.getMonth() + 1;
  if (now.getDate() < sd) {
    m -= 1;
    if (m === 0) {
      m = 12;
      y -= 1;
    }
  }
  return `${y}-${String(m).padStart(2, "0")}`;
}

export function shiftKey(key: string, delta: number): string {
  const [y, m] = key.split("-").map(Number) as [number, number];
  const d = new Date(y, m - 1 + delta, 1);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}`;
}

export function isPeriodKey(v: string | null | undefined): v is string {
  return !!v && /^\d{4}-(0[1-9]|1[0-2])$/.test(v);
}
