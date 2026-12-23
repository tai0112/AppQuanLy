import type { NextRequest } from "next/server";
import { z } from "zod";
import { serverConfig } from "@/server/lintin/config";
import { runtime } from "@/server/runtime";
import { clientIp } from "@/server/security";
import { checkOrigin, fail, json } from "@/server/http";
import { sessionCookieName, sessionCookieOptions } from "@/server/session/cookie";
import { UpstreamTimeoutError } from "@/server/lintin/upstream";

export const dynamic = "force-dynamic";

const Body = z.object({ login: z.string().trim().min(1).max(200), password: z.string().min(1).max(200) }).strict();

export async function POST(req: NextRequest) {
  const bad = checkOrigin(req);
  if (bad) return bad;
  const { gateway, loginLimiter } = runtime();
  // Next gọi API nội bộ trực tiếp → giới hạn đăng nhập ngay tại web (NGINX API không thấy IP thật)
  const ip = clientIp(req.headers, serverConfig().trustProxy);
  const limit = loginLimiter.take(`ip:${ip}`);
  if (!limit.ok) return fail(429, "RATE_LIMITED", `Thử đăng nhập quá nhiều lần. Thử lại sau ${limit.retryAfterSec} giây.`, null, { "Retry-After": String(limit.retryAfterSec) });

  const parsed = Body.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return fail(422, "VALIDATION_ERROR", "Nhập tên đăng nhập và mật khẩu");
  try {
    const r = await gateway.login(parsed.data.login, parsed.data.password, ip);
    if ("result" in r) {
      const status = r.result.status === 200 ? 502 : r.result.status;
      return json(
        status,
        r.result.body ?? { success: false, data: null, error: { code: "LOGIN_FAILED", message: "Đăng nhập thất bại" } },
        r.result.retryAfter ? { "Retry-After": r.result.retryAfter } : undefined,
      );
    }
    const res = json(200, { success: true, data: { userId: r.session.userId, displayName: r.session.displayName }, error: null });
    res.cookies.set(sessionCookieName(), r.session.id, { ...sessionCookieOptions(), maxAge: Math.floor(serverConfig().sessionIdleMs / 1000) });
    return res;
  } catch (e) {
    if (e instanceof UpstreamTimeoutError) return fail(504, "UPSTREAM_TIMEOUT", "Máy chủ phản hồi quá lâu, thử lại");
    return fail(502, "UPSTREAM_UNAVAILABLE", "Không kết nối được máy chủ");
  }
}
