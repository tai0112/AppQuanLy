import type { NextRequest } from "next/server";
import { runtime } from "@/server/runtime";
import { buildPath, checkBody, filterQuery, hasAnyPerm, matchRoute } from "@/server/lintin/routes";
import { IMAGE_TYPES, UpstreamTimeoutError } from "@/server/lintin/upstream";
import { checkCsrf, checkOrigin, expired, fail, getSession, json } from "@/server/http";

export const dynamic = "force-dynamic";

type Ctx = { params: Promise<{ path: string[] }> };

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

async function handle(req: NextRequest, ctx: Ctx) {
  const { path } = await ctx.params;
  const match = matchRoute(req.method, path);
  if (!match) return fail(404, "NOT_FOUND", "Không có chức năng này");
  const bad = checkOrigin(req);
  if (bad) return bad;
  const s = getSession(req);
  if (!s) return expired();
  const csrf = checkCsrf(req, s);
  if (csrf) return csrf;

  const { gateway } = runtime();
  // Kiểm tra quyền ở BFF (API .NET kiểm tra lại trên từng yêu cầu)
  if (match.route.perms) {
    const perms = await gateway.permissions(s).catch(() => null);
    if (!perms) return s.destroyed ? expired() : fail(502, "UPSTREAM_UNAVAILABLE", "Không tải được quyền");
    if (!hasAnyPerm(perms.codes, match.route.perms)) return fail(403, "FORBIDDEN", "Bạn không có quyền thực hiện thao tác này");
  }

  let body: unknown = undefined;
  // DELETE chỉ nhận body khi route khai báo (vd lý do xoá của quản trị viên — không đưa lên URL)
  if (req.method !== "GET" && (req.method !== "DELETE" || match.route.body)) {
    const text = await req.text();
    if (text.length > 64_000) return fail(413, "PAYLOAD_TOO_LARGE", "Dữ liệu gửi lên quá lớn");
    try {
      body = text ? JSON.parse(text) : undefined;
    } catch {
      return fail(400, "BAD_JSON", "Dữ liệu không hợp lệ");
    }
  }
  const checked = checkBody(match.route, body);
  if (!checked.ok) return fail(400, "FIELD_NOT_ALLOWED", checked.field ? `Trường không được phép: ${checked.field}` : "Dữ liệu không hợp lệ");

  const headers: Record<string, string> = {};
  if (match.route.accessHeader) {
    const access = req.headers.get("x-data-access-id");
    if (!access || !UUID.test(access)) return fail(403, "ACCESS_REQUIRED", "Chưa mở phiên truy cập dữ liệu");
    headers["X-Data-Access-Id"] = access;
  }

  try {
    const r = await gateway.call(s, {
      method: req.method,
      path: buildPath(match.route, match.params),
      query: filterQuery(match.route, req.nextUrl.searchParams),
      body: checked.value,
      headers,
      binary: match.route.binary,
    });
    if ("expired" in r) return expired();
    if (match.route.binary && r.bytes && r.contentType && IMAGE_TYPES.includes(r.contentType)) {
      return new Response(r.bytes, {
        status: 200,
        headers: {
          "Content-Type": r.contentType,
          "Cache-Control": "private, no-store",
          "X-Content-Type-Options": "nosniff",
          "Content-Security-Policy": "default-src 'none'; sandbox",
          "Content-Disposition": "inline",
        },
      });
    }
    const extra: Record<string, string> = {};
    if (r.retryAfter) extra["Retry-After"] = r.retryAfter;
    return json(r.status, r.body ?? { success: r.status < 400, data: null, error: r.status < 400 ? null : { code: "HTTP_" + r.status, message: "Lỗi máy chủ" } }, extra);
  } catch (e) {
    const write = req.method !== "GET";
    if (e instanceof UpstreamTimeoutError)
      return fail(504, "UPSTREAM_TIMEOUT", write ? "Máy chủ phản hồi quá lâu — chưa rõ đã lưu hay chưa. Tải lại để kiểm tra trước khi thử lại." : "Máy chủ phản hồi quá lâu, thử lại");
    return fail(502, "UPSTREAM_UNAVAILABLE", write ? "Mất kết nối máy chủ — chưa rõ đã lưu hay chưa. Tải lại để kiểm tra." : "Không kết nối được máy chủ");
  }
}

export const GET = handle;
export const POST = handle;
export const PUT = handle;
export const PATCH = handle;
export const DELETE = handle;
