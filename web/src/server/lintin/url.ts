/**
 * Ghép URL API: base phải kết thúc bằng đúng một "/api/v1" (vd http://127.0.0.1:5000/api/v1);
 * path là đường dẫn tương đối SAU /api/v1 (vd "/me/transactions"). Không để ra /api/api hay mất tiền tố.
 */
export function joinApiUrl(base: string, path: string, query?: URLSearchParams): string {
  const b = base.trim().replace(/\/+$/, "");
  if (!/^https?:\/\/[^/]+(\/.*)?\/api\/v1$/i.test(b)) throw new Error("LINTIN_API_BASE_URL phải kết thúc bằng /api/v1");
  if ((b.match(/\/api\/v1/gi) ?? []).length !== 1) throw new Error("LINTIN_API_BASE_URL chứa /api/v1 nhiều lần");
  let p = path.trim();
  if (!p.startsWith("/")) p = "/" + p;
  if (/^\/api(\/|$)/i.test(p)) throw new Error("Đường dẫn không được bắt đầu bằng /api (đã có trong base)");
  if (p.includes("..") || p.includes("//") || /[?#]/.test(p)) throw new Error("Đường dẫn không hợp lệ");
  const qs = query && [...query.keys()].length > 0 ? "?" + query.toString() : "";
  return b + p + qs;
}
