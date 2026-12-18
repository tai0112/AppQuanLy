import type { NextRequest } from "next/server";
import { runtime } from "@/server/runtime";
import { checkOrigin, clearSessionCookie, getSession, json } from "@/server/http";

export const dynamic = "force-dynamic";

/** Đăng xuất: thu hồi refresh token ở API; LUÔN xoá cookie + phiên kể cả khi API lỗi. */
export async function POST(req: NextRequest) {
  const bad = checkOrigin(req);
  if (bad) return bad;
  const s = getSession(req);
  if (s) await runtime().gateway.logout(s).catch(() => undefined);
  return clearSessionCookie(json(200, { success: true, data: true, error: null }));
}
