"use client";

import { classifyStatus, fallbackError, parseRetryAfter, type ErrorKind } from "./http-errors";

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
  /** permanent (413/415/422/403/404) — đừng gửi lại y nguyên; temporary (429/502/503/504/mất mạng) — thử lại sau. */
  get kind(): ErrorKind {
    return classifyStatus(this.status);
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

type Envelope = { success?: boolean; data?: unknown; error?: { code?: unknown; message?: unknown; details?: unknown } | null };

/**
 * Dựng BffError từ phản hồi lỗi. `body` là JSON đã đọc (null khi không phải JSON — vd trang HTML 413 / 429 / 502 / 503
 * của proxy): khi đó dùng mã + câu báo ổn định theo status. Retry-After nhận cả số giây lẫn HTTP-date.
 */
export function errorFromResponse(status: number, retryAfterHeader: string | null, body: unknown, write = false): BffError {
  const e = body && typeof body === "object" ? (body as Envelope).error : null;
  const fb = fallbackError(status, write);
  const code = e && typeof e.code === "string" && e.code ? e.code : fb.code;
  const message = e && typeof e.message === "string" && e.message ? e.message : fb.message;
  let retryAfter = parseRetryAfter(retryAfterHeader);
  const ra = e?.details && typeof e.details === "object" ? (e.details as Record<string, unknown>).retryAfterSeconds : undefined;
  if (retryAfter === undefined && typeof ra === "number" && ra > 0) retryAfter = Math.ceil(ra);
  return new BffError(status, code, message, e?.details ?? undefined, retryAfter);
}

/** Truy vấn đọc (react-query) có nên tự thử lại: chỉ lỗi tạm thời / 5xx; Retry-After > 30 giây thì không. */
export function shouldRetryQuery(err: unknown): boolean {
  if (!(err instanceof BffError)) return true;
  if (err.retryAfter !== undefined && err.retryAfter > 30) return false;
  return err.kind === "temporary" || (err.status >= 500 && err.status !== 501);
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
  const env = (await res.json().catch(() => null)) as { success: boolean; data: T } | null;
  if (res.ok && env?.success) return env.data;
  const err = errorFromResponse(res.status, res.headers.get("retry-after"), env, method !== "GET");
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
  const env = await res.json().catch(() => null);
  if (res.status === 401) {
    const next = encodeURIComponent(window.location.pathname);
    // eslint-disable-next-line @next/next/no-location-assign-relative-destination
    window.location.assign(`/login?expired=1&next=${next}`);
  }
  const err = errorFromResponse(res.status, res.headers.get("retry-after"), env);
  throw res.ok ? new BffError(res.status, err.code, "Không tải được ảnh") : err;
}
