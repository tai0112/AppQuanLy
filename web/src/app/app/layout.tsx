import { guardArea } from "@/server/session/guard";
import { SessionProvider } from "@/components/providers";
import { Shell } from "@/components/shell/shell";

export const dynamic = "force-dynamic";

export default async function PersonalLayout({ children }: { children: React.ReactNode }) {
  const u = await guardArea("app", "/app");
  return (
    <SessionProvider initialUserId={u.userId}>
      <Shell area="app">{children}</Shell>
    </SessionProvider>
  );
}
