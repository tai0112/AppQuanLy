import "server-only";
import { redirect } from "next/navigation";
import { currentUser } from "./current";
import { ADMIN_CODES, PERSONAL_CODES, hasAny, personalHome } from "@/lib/perms";

/** Bảo vệ khu vực ở Server Component: chưa đăng nhập → /login; không có quyền khu vực → khu còn lại hoặc /no-access. */
export async function guardArea(area: "app" | "admin", next: string) {
  const u = await currentUser();
  if (!u) redirect(`/login?next=${encodeURIComponent(next)}`);
  const codes = u.permissions.codes;
  const ok = area === "app" ? hasAny(codes, PERSONAL_CODES) : hasAny(codes, ADMIN_CODES);
  if (!ok) {
    if (area === "admin" && hasAny(codes, PERSONAL_CODES)) redirect(personalHome(codes));
    if (area === "app" && hasAny(codes, ADMIN_CODES)) redirect("/admin");
    redirect("/no-access");
  }
  return u;
}
