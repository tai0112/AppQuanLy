"use client";

/** Lỗi từ BFF / API (đã bóc phong bì ApiResponse). */
export class BffError extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
    message: string,
    readonly details?: unknown,
    readonly retryAfter?: number,
  ) {
    super(message);
  }
  /** Lỗi theo trường (422 VALIDATION_ERROR): { field: message } */
  get fieldErrors(): Record<string, string> {
    const d = this.details;
    if (!d || typeof d !== "object") return {};
    const out: Record<string, string> = {};
    for (const [k, v] of Object.entries(d as Record<string, unknown>)) if (typeof v === "string") out[k.charAt(0).toLowerCase() + k.slice(1)] = v;
    return out;
  }
}

let csrfToken: string | null = null;
export function setCsrf(token: string | null) {
  csrfToken = token;
}

export interface BffOptions {
  method?: "GET" | "POST" | "PUT" | "PATCH" | "DELETE";
  query?: Record<string, string | number | boolean | null | undefined>;
  body?: unknown;
  accessId?: string | null;
  signal?: AbortSignal;
  /** Mặc định 401 = phiên hết hạn → về trang đăng nhập. Tắt cho chính form đăng nhập (401 = sai tài khoản / mật khẩu). */
  redirectOn401?: boolean;
}

/** Gọi /bff/api/<path> cùng origin. Không gửi token; cookie phiên HttpOnly tự đi kèm. */
export async function bff<T>(path: string, opts: BffOptions = {}): Promise<T> {
  const url = new URL("/bff/api" + path, window.location.origin);
  for (const [k, v] of Object.entries(opts.query ?? {})) if (v !== undefined && v !== null && v !== "") url.searchParams.set(k, String(v));
  return request<T>(url.toString(), opts);
}

export async function request<T>(url: string, opts: BffOptions = {}): Promise<T> {
  const method = opts.method ?? "GET";
  const headers: Record<string, string> = { Accept: "application/json" };
  if (opts.body !== undefined) headers["Content-Type"] = "application/json";
  if (method !== "GET" && csrfToken) headers["X-CSRF-Token"] = csrfToken;
  if (opts.accessId) headers["X-Data-Access-Id"] = opts.accessId;
  let res: Response;
  try {
    res = await fetch(url, { method, headers, body: opts.body === undefined ? undefined : JSON.stringify(opts.body), signal: opts.signal, credentials: "same-origin", cache: "no-store" });
  } catch (e) {
    if (e instanceof DOMException && e.name === "AbortError") throw e;
    throw new BffError(0, "OFFLINE", method === "GET" ? "Mất kết nối mạng" : "Mất kết nối — chưa rõ đã lưu hay chưa. Tải lại để kiểm tra.");
  }
  const env = (await res.json().catch(() => null)) as { success: boolean; data: T; error: { code: string; message: string; details?: unknown } | null } | null;
  if (res.ok && env?.success) return env.data;
  const retry = Number(res.headers.get("retry-after"));
  const err = new BffError(res.status, env?.error?.code ?? `HTTP_${res.status}`, env?.error?.message ?? "Có lỗi xảy ra", env?.error?.details, Number.isFinite(retry) && retry > 0 ? retry : undefined);
  if (res.status === 401 && opts.redirectOn401 !== false && typeof window !== "undefined") {
    const next = encodeURIComponent(window.location.pathname);
    // Tải lại toàn trang có chủ đích: xoá mọi bộ nhớ đệm phía client của tài khoản hiện tại
    // eslint-disable-next-line @next/next/no-location-assign-relative-destination
    window.location.assign(`/login?expired=1&next=${next}`);
  }
  throw err;
}

/**
 * Tải ảnh qua BFF (cùng cookie phiên, không token / accessId trên URL — accessId đi bằng header). Trả Blob;
 * lỗi trả JSON như bff(). Người gọi tạo / thu hồi object URL.
 */
export async function bffBlob(path: string, opts: Pick<BffOptions, "accessId" | "signal"> = {}): Promise<Blob> {
  const headers: Record<string, string> = { Accept: "image/*, application/json" };
  if (opts.accessId) headers["X-Data-Access-Id"] = opts.accessId;
  let res: Response;
  try {
    res = await fetch(new URL("/bff/api" + path, window.location.origin), { headers, signal: opts.signal, credentials: "same-origin", cache: "no-store" });
  } catch (e) {
    if (e instanceof DOMException && e.name === "AbortError") throw e;
    throw new BffError(0, "OFFLINE", "Mất kết nối mạng");
  }
  if (res.ok && (res.headers.get("content-type") ?? "").startsWith("image/")) return res.blob();
  const env = (await res.json().catch(() => null)) as { error?: { code: string; message: string } } | null;
  if (res.status === 401) {
    const next = encodeURIComponent(window.location.pathname);
    // eslint-disable-next-line @next/next/no-location-assign-relative-destination
    window.location.assign(`/login?expired=1&next=${next}`);
  }
  throw new BffError(res.status, env?.error?.code ?? `HTTP_${res.status}`, env?.error?.message ?? "Không tải được ảnh");
}
