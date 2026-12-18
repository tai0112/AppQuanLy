/** Kiểm tra nguồn gốc / CSRF / giới hạn tần suất cho BFF. Không phụ thuộc Next để kiểm thử đơn vị được. */

export function sameOrigin(origin: string | null, allowed: string[], hostOrigin?: string): boolean {
  if (!origin) return false;
  return allowed.includes(origin) || (!!hostOrigin && origin === hostOrigin);
}

/** So sánh chuỗi thời gian hằng (tránh lộ token qua thời gian so sánh). */
export function safeEqual(a: string | null | undefined, b: string): boolean {
  if (!a || a.length !== b.length) return false;
  let x = 0;
  for (let i = 0; i < a.length; i++) x |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return x === 0;
}

/**
 * IP người dùng. Chỉ tin header proxy khi TRUST_PROXY=1 (Next chỉ nhận kết nối từ NGINX nội bộ):
 * ưu tiên CF-Connecting-IP (Cloudflare Tunnel), rồi phần tử CUỐI của X-Forwarded-For (do NGINX nối thêm).
 */
export function clientIp(headers: Headers, trustProxy: boolean): string {
  if (!trustProxy) return "direct";
  const cf = headers.get("cf-connecting-ip")?.trim();
  if (cf) return cf;
  const xff = headers.get("x-forwarded-for");
  if (xff) {
    const parts = xff.split(",").map((s) => s.trim()).filter(Boolean);
    if (parts.length) return parts[parts.length - 1]!;
  }
  return headers.get("x-real-ip")?.trim() || "unknown";
}

export class RateLimiter {
  private readonly hits = new Map<string, number[]>();
  constructor(
    private readonly limit: number,
    private readonly windowMs: number,
    private readonly now: () => number = Date.now,
  ) {}

  /** true = được phép; false = vượt giới hạn (kèm số giây chờ). */
  take(key: string): { ok: true } | { ok: false; retryAfterSec: number } {
    const t = this.now();
    const list = (this.hits.get(key) ?? []).filter((x) => t - x < this.windowMs);
    if (list.length >= this.limit) {
      this.hits.set(key, list);
      return { ok: false, retryAfterSec: Math.max(1, Math.ceil((list[0]! + this.windowMs - t) / 1000)) };
    }
    list.push(t);
    this.hits.set(key, list);
    return { ok: true };
  }

  sweep() {
    const t = this.now();
    for (const [k, v] of this.hits) if (v.every((x) => t - x >= this.windowMs)) this.hits.delete(k);
  }
}
