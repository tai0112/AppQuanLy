/**
 * Ánh xạ lỗi HTTP dùng chung cho trình duyệt (lib/bff) và BFF (server/lintin/upstream). Proxy (NGINX / Cloudflare)
 * có thể trả HTML thay vì ApiResponse cho 413 / 429 / 502 / 503 / 504 — luôn quy về mã ổn định + câu báo tiếng Việt.
 */

/** permanent: gửi lại y nguyên vẫn lỗi; temporary: có thể thử lại sau (tôn trọng Retry-After); other: còn lại. */
export type ErrorKind = "permanent" | "temporary" | "other";

const PERMANENT = new Set([413, 415, 422, 403, 404]);
const TEMPORARY = new Set([429, 502, 503, 504]);

/** status 0 = lỗi mạng (fetch ném lỗi). */
export function classifyStatus(status: number): ErrorKind {
  if (status === 0 || TEMPORARY.has(status)) return "temporary";
  if (PERMANENT.has(status)) return "permanent";
  return "other";
}

/** Retry-After: delta-seconds hoặc HTTP-date → số giây (≥ 1, làm tròn lên); không hợp lệ → undefined. */
export function parseRetryAfter(value: string | null | undefined, now: number = Date.now()): number | undefined {
  const v = value?.trim();
  if (!v) return undefined;
  if (/^\d+$/.test(v)) {
    const n = Number(v);
    return n > 0 ? n : undefined;
  }
  const at = Date.parse(v);
  if (!Number.isFinite(at)) return undefined;
  const sec = Math.ceil((at - now) / 1000);
  return sec > 0 ? sec : undefined;
}

const UNSURE = " — chưa rõ đã lưu hay chưa. Tải lại để kiểm tra trước khi thử lại.";

/** Mã + câu báo khi phản hồi lỗi không phải ApiResponse (HTML của proxy, rỗng…). `write` = thao tác ghi. */
export function fallbackError(status: number, write = false): { code: string; message: string } {
  switch (status) {
    case 413:
      return { code: "PAYLOAD_TOO_LARGE", message: "Dữ liệu gửi lên quá lớn" };
    case 415:
      return { code: "UNSUPPORTED_MEDIA_TYPE", message: "Định dạng dữ liệu không được hỗ trợ" };
    case 429:
      return { code: "RATE_LIMITED", message: "Thao tác quá nhanh, vui lòng thử lại sau ít phút" };
    case 502:
      return { code: "UPSTREAM_UNAVAILABLE", message: write ? "Mất kết nối máy chủ" + UNSURE : "Không kết nối được máy chủ, thử lại sau" };
    case 503:
      return { code: "BUSY", message: "Máy chủ đang bận, vui lòng thử lại sau" };
    case 504:
      return { code: "UPSTREAM_TIMEOUT", message: write ? "Máy chủ phản hồi quá lâu" + UNSURE : "Máy chủ phản hồi quá lâu, thử lại sau" };
    case 403:
      return { code: "FORBIDDEN", message: "Bạn không có quyền thực hiện thao tác này" };
    case 404:
      return { code: "NOT_FOUND", message: "Không tìm thấy dữ liệu" };
    default:
      return status >= 200 && status < 300
        ? { code: "BAD_RESPONSE", message: "Máy chủ trả dữ liệu không hợp lệ" }
        : { code: `HTTP_${status}`, message: `Có lỗi xảy ra (mã ${status})` };
  }
}

/**
 * Thời gian chờ trước lần thử lại thứ `attempt` (0-based): luỹ thừa 2 có jitter, trần `capMs`, không sớm hơn Retry-After.
 */
export function retryDelayMs(attempt: number, retryAfterSec?: number, random: () => number = Math.random, capMs = 30_000): number {
  const exp = Math.min(capMs, 1000 * 2 ** Math.max(0, attempt));
  const jittered = exp / 2 + random() * (exp / 2);
  if (!retryAfterSec) return Math.round(jittered);
  return Math.round(Math.max(jittered, retryAfterSec * 1000 + random() * 250));
}
