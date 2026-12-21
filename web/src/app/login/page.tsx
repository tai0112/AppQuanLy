import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { currentUser } from "@/server/session/current";
import { Logo } from "@/components/shell/logo";
import { Landscape } from "./landscape";
import { LoginForm } from "./login-form";

export const metadata: Metadata = { title: "Đăng nhập" };
export const dynamic = "force-dynamic";

export default async function LoginPage({ searchParams }: { searchParams: Promise<{ next?: string; expired?: string }> }) {
  const sp = await searchParams;
  if (await currentUser()) redirect("/");
  // Chỉ chấp nhận đường dẫn nội bộ (chống chuyển hướng mở)
  const next = sp.next && /^\/(app|admin)(\/[\w\-/]*)?$/.test(sp.next) ? sp.next : "/";
  return (
    <main className="grid min-h-dvh place-items-center bg-[radial-gradient(ellipse_at_top_left,var(--brand-100),transparent_65%)] p-4 sm:p-8">
      <div className="surface anim-in grid w-full max-w-md overflow-hidden rounded-[28px] shadow-[0_24px_80px_-32px_rgba(32,28,56,0.32)] lg:max-w-[1000px] lg:grid-cols-[46%_54%]">
        <aside className="relative isolate hidden min-h-[596px] overflow-hidden bg-[var(--p-nav)] p-11 text-white lg:block">
          <div className="flex items-center gap-3 text-2xl font-bold tracking-tight"><Logo />LinTin</div>
          <div className="relative z-10 mt-16 text-[40px] leading-[1.18] font-semibold tracking-tight">
            Từng khoản nhỏ,<br />
            <span className="text-[#ffdaae]">mục tiêu lớn.</span>
          </div>
          <Landscape />
        </aside>
        <LoginForm next={next} expired={sp.expired === "1"} />
      </div>
    </main>
  );
}
