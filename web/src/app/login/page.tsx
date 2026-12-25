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
    <main className="grid min-h-dvh place-items-center login-sky p-4 sm:p-8">
      <div className="surface anim-in grid w-full max-w-md overflow-hidden rounded-[28px] shadow-[0_32px_90px_-34px_rgba(32,28,56,0.45)] lg:max-w-[1000px] lg:grid-cols-[46%_54%]">
        <aside className="login-art relative isolate h-[204px] overflow-hidden bg-[var(--p-nav)] p-6 text-white lg:h-auto lg:min-h-[596px] lg:p-11">
          <div className="flex items-center gap-3 text-2xl font-bold tracking-tight"><Logo />LinTin</div>
          <div className="relative z-10 mt-4 text-xl leading-snug font-semibold tracking-tight lg:mt-16 lg:text-[40px] lg:leading-[1.18]">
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
