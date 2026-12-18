import { guardArea } from "@/server/session/guard";
import { SessionProvider } from "@/components/providers";
import { Shell } from "@/components/shell/shell";

export const dynamic = "force-dynamic";

export default async function AdminLayout({ children }: { children: React.ReactNode }) {
  const u = await guardArea("admin", "/admin");
  return (
    <SessionProvider initialUserId={u.userId}>
      <Shell area="admin">{children}</Shell>
    </SessionProvider>
  );
}
