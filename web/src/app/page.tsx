import { redirect } from "next/navigation";
import { currentUser } from "@/server/session/current";
import { ADMIN_CODES, PERSONAL_CODES, hasAny, personalHome } from "@/lib/perms";

export const dynamic = "force-dynamic";

/** Mặc định vào Cá nhân; tài khoản chỉ có quyền quản trị vào thẳng /admin; không có chức năng → trang thiếu quyền. */
export default async function Home() {
  const u = await currentUser();
  if (!u) redirect("/login");
  if (hasAny(u.permissions.codes, PERSONAL_CODES)) redirect(personalHome(u.permissions.codes));
  if (hasAny(u.permissions.codes, ADMIN_CODES)) redirect("/admin");
  redirect("/no-access");
}
