import "server-only";
import { NextResponse, type NextRequest } from "next/server";
import { serverConfig } from "./lintin/config";
import { safeEqual, sameOrigin } from "./security";
import { runtime } from "./runtime";
import { sessionCookieName, sessionCookieOptions } from "./session/cookie";
import type { WebSession } from "./session/store";

export function json(status: number, body: unknown, extra?: Record<string, string>) {
  const res = NextResponse.json(body, { status });
  res.headers.set("Cache-Control", "no-store");
  if (extra) for (const [k, v] of Object.entries(extra)) res.headers.set(k, v);
  return res;
}

export function fail(status: number, code: string, message: string, details?: unknown, extra?: Record<string, string>) {
  return json(status, { success: false, data: null, error: { code, message, details: details ?? null } }, extra);
}

/** Origin của chính trang (sau proxy tin cậy) để so khớp; không tin Host khi không có TRUST_PROXY. */
function hostOrigin(req: NextRequest): string | undefined {
  const cfg = serverConfig();
  if (!cfg.trustProxy) return undefined;
  const host = req.headers.get("x-forwarded-host") ?? req.headers.get("host");
  const proto = req.headers.get("x-forwarded-proto") ?? "https";
  return host ? `${proto}://${host}` : undefined;
}

/** Thao tác ghi: Origin phải là web này. */
export function checkOrigin(req: NextRequest): NextResponse | null {
  if (req.method === "GET" || req.method === "HEAD") return null;
  if (!sameOrigin(req.headers.get("origin"), serverConfig().origins, hostOrigin(req)))
    return fail(403, "BAD_ORIGIN", "Yêu cầu không xuất phát từ trang web này");
  return null;
}

export function getSession(req: NextRequest): WebSession | undefined {
  return runtime().gateway.store.get(req.cookies.get(sessionCookieName())?.value);
}

/** Thao tác ghi cần header X-CSRF-Token khớp phiên (ngoài kiểm tra Origin + SameSite=Lax). */
export function checkCsrf(req: NextRequest, s: WebSession): NextResponse | null {
  if (req.method === "GET" || req.method === "HEAD") return null;
  if (!safeEqual(req.headers.get("x-csrf-token"), s.csrf)) return fail(403, "CSRF", "Phiên làm việc không hợp lệ, tải lại trang");
  return null;
}

export function clearSessionCookie(res: NextResponse) {
  res.cookies.set(sessionCookieName(), "", { ...sessionCookieOptions(), maxAge: 0 });
  return res;
}

export function expired() {
  return clearSessionCookie(fail(401, "SESSION_EXPIRED", "Phiên đăng nhập đã hết hạn, vui lòng đăng nhập lại"));
}
