import "server-only";
import { cookies } from "next/headers";
import { runtime } from "../runtime";
import { sessionCookieName } from "./cookie";
import type { MyPermissions } from "../lintin/types";

export interface CurrentUser {
  userId: string;
  username: string;
  displayName: string;
  permissions: MyPermissions;
}

/** Dùng trong Server Components / layout: phiên + quyền hiện tại (null = chưa đăng nhập / hết phiên). */
export async function currentUser(): Promise<CurrentUser | null> {
  const jar = await cookies();
  const { gateway } = runtime();
  const s = gateway.store.get(jar.get(sessionCookieName())?.value);
  if (!s) return null;
  const permissions = await gateway.permissions(s).catch(() => null);
  if (!permissions || s.destroyed) return null;
  return { userId: s.userId, username: s.username, displayName: s.displayName, permissions };
}
