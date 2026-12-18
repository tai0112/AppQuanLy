import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { currentUser } from "@/server/session/current";
import { LoginForm } from "./login-form";

export const metadata: Metadata = { title: "Đăng nhập" };
export const dynamic = "force-dynamic";

export default async function LoginPage({ searchParams }: { searchParams: Promise<{ next?: string; expired?: string }> }) {
  const sp = await searchParams;
  if (await currentUser()) redirect("/");
  // Chỉ chấp nhận đường dẫn nội bộ (chống chuyển hướng mở)
  const next = sp.next && /^\/(app|admin)(\/[\w\-/]*)?$/.test(sp.next) ? sp.next : "/";
  return (
    <main className="grid min-h-screen place-items-center px-4">
      <LoginForm next={next} expired={sp.expired === "1"} />
    </main>
  );
}
