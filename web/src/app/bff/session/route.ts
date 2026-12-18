import type { NextRequest } from "next/server";
import { runtime } from "@/server/runtime";
import { expired, getSession, json } from "@/server/http";

export const dynamic = "force-dynamic";

/** Thông tin phiên cho giao diện: người dùng, quyền, mã CSRF. Không trả token. ?refresh=1 → tải lại quyền. */
export async function GET(req: NextRequest) {
  const s = getSession(req);
  if (!s) return expired();
  const perms = await runtime().gateway.permissions(s, req.nextUrl.searchParams.get("refresh") === "1").catch(() => null);
  if (!perms || s.destroyed) return expired();
  return json(200, {
    success: true,
    data: { userId: s.userId, username: s.username, displayName: s.displayName, csrf: s.csrf, roles: perms.roles, codes: perms.codes },
    error: null,
  });
}
