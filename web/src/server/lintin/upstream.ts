import type { ApiEnvelope, UpstreamResult } from "./types";
import { joinApiUrl } from "./url";

export interface UpstreamRequest {
  method: string;
  path: string;
  query?: URLSearchParams;
  body?: unknown;
  token?: string;
  headers?: Record<string, string>;
  /** Nhận phản hồi ảnh (200 + Content-Type ảnh) dạng nhị phân; lỗi vẫn là JSON. */
  binary?: boolean;
}

/** Kiểu ảnh raster được chuyển tiếp cho trình duyệt (không bao giờ HTML / SVG). */
export const IMAGE_TYPES = ["image/jpeg", "image/png", "image/webp", "image/gif", "image/heic"];

export type FetchLike = (url: string, init: RequestInit) => Promise<Response>;

export class UpstreamTimeoutError extends Error {
  constructor() {
    super("Máy chủ phản hồi quá lâu");
  }
}

/** Gọi API .NET. Chỉ gửi các header được chỉ định; không chuyển tiếp header / cookie của trình duyệt. */
export async function callUpstream(base: string, req: UpstreamRequest, opts: { fetchImpl?: FetchLike; timeoutMs: number }): Promise<UpstreamResult> {
  const url = joinApiUrl(base, req.path, req.query);
  const headers: Record<string, string> = { Accept: req.binary ? "image/*, application/json" : "application/json", ...(req.headers ?? {}) };
  if (req.token) headers.Authorization = `Bearer ${req.token}`;
  if (req.body !== undefined) headers["Content-Type"] = "application/json";
  const f = opts.fetchImpl ?? fetch;
  let res: Response;
  try {
    res = await f(url, {
      method: req.method,
      headers,
      body: req.body === undefined ? undefined : JSON.stringify(req.body),
      signal: AbortSignal.timeout(opts.timeoutMs),
      cache: "no-store",
      redirect: "manual",
    });
  } catch (e) {
    if (e instanceof Error && (e.name === "TimeoutError" || e.name === "AbortError")) throw new UpstreamTimeoutError();
    throw e;
  }
  const www = res.headers.get("www-authenticate") ?? "";
  const contentType = (res.headers.get("content-type") ?? "").split(";")[0]!.trim().toLowerCase();
  if (req.binary && res.status === 200 && IMAGE_TYPES.includes(contentType)) {
    return { status: 200, body: null, bytes: await res.arrayBuffer(), contentType, retryAfter: null, authChallenge: false };
  }
  let body: ApiEnvelope | null = null;
  const text = await res.text();
  if (text) {
    try {
      body = JSON.parse(text) as ApiEnvelope;
    } catch {
      body = { success: false, data: null, error: { code: "BAD_UPSTREAM", message: "Máy chủ trả dữ liệu không hợp lệ" } };
    }
  }
  return {
    status: res.status,
    body,
    retryAfter: res.headers.get("retry-after"),
    authChallenge: res.status === 401 && /bearer/i.test(www),
  };
}
