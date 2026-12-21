import { redirect } from "next/navigation";
import { ADMIN_CODES, hasAny, personalHome } from "@/lib/perms";
import { guardArea } from "@/server/session/guard";
import HistoryList from "./history-list";

export default async function HistoryPage() {
  const { permissions } = await guardArea("app", "/app/history");
  if (!hasAny(permissions.codes, ADMIN_CODES)) redirect(personalHome(permissions.codes));
  return <HistoryList />;
}
