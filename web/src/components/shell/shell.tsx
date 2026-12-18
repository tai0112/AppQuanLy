"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { useState, type ReactNode } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { adminNav, hasAny, personalNav, ADMIN_CODES, PERSONAL_CODES } from "@/lib/perms";
import { request } from "@/lib/bff";
import { useSession } from "../providers";

export function Shell({ area, children }: { area: "app" | "admin"; children: ReactNode }) {
  const { session } = useSession();
  const path = usePathname();
  const qc = useQueryClient();
  const [menu, setMenu] = useState(false);
  const [leaving, setLeaving] = useState(false);
  const nav = (area === "app" ? personalNav : adminNav).filter((n) => hasAny(session.codes, n.codes));
  const canApp = hasAny(session.codes, PERSONAL_CODES);
  const canAdmin = hasAny(session.codes, ADMIN_CODES);

  async function logout() {
    setLeaving(true);
    try {
      await request("/bff/auth/logout", { method: "POST" });
    } catch {
      /* luôn xoá phía client */
    }
    qc.clear();
    // Tải lại toàn trang có chủ đích: xoá mọi bộ nhớ đệm phía client của tài khoản hiện tại
    // eslint-disable-next-line @next/next/no-location-assign-relative-destination
    window.location.assign("/login");
  }

  const active = (href: string) => (href === "/app" || href === "/admin" ? path === href : path.startsWith(href));

  return (
    <div className="min-h-screen lg:grid lg:grid-cols-[248px_1fr]">
      <a href="#main" className="sr-only focus:not-sr-only focus:fixed focus:left-3 focus:top-3 focus:z-50 focus:rounded-lg focus:bg-brand-600 focus:px-3 focus:py-2 focus:text-white">
        Bỏ qua điều hướng
      </a>
      <aside
        className={`surface fixed inset-y-0 left-0 z-40 flex w-[248px] flex-col border-r border-soft transition-transform duration-200 lg:sticky lg:top-0 lg:h-screen lg:translate-x-0 ${
          menu ? "translate-x-0" : "-translate-x-full"
        }`}
        aria-label="Điều hướng chính"
      >
        <div className="flex items-center gap-2 px-5 py-5">
          <span className="grid size-9 place-items-center rounded-xl bg-brand-600 font-bold text-white">L</span>
          <span className="text-lg font-semibold">LinTin</span>
        </div>
        {canApp && canAdmin && (
          <div className="mx-4 mb-3 grid grid-cols-2 rounded-xl surface-2 p-1 text-sm" role="tablist" aria-label="Khu vực">
            <Link role="tab" aria-selected={area === "app"} href="/app" className={`rounded-lg px-2 py-1.5 text-center transition-colors ${area === "app" ? "surface shadow-sm font-medium" : "text-muted"}`}>
              Cá nhân
            </Link>
            <Link role="tab" aria-selected={area === "admin"} href="/admin" className={`rounded-lg px-2 py-1.5 text-center transition-colors ${area === "admin" ? "surface shadow-sm font-medium" : "text-muted"}`}>
              Quản trị
            </Link>
          </div>
        )}
        <nav className="flex flex-1 flex-col gap-1 px-3">
          {nav.map((n) => (
            <Link
              key={n.href}
              href={n.href}
              onClick={() => setMenu(false)}
              aria-current={active(n.href) ? "page" : undefined}
              className={`flex items-center gap-3 rounded-xl px-3 py-2 transition-colors ${active(n.href) ? "bg-brand-500/12 font-medium text-brand-600 dark:text-brand-100" : "hover:bg-black/5 dark:hover:bg-white/5"}`}
            >
              <span className="w-5 text-center" aria-hidden>
                {n.icon}
              </span>
              {n.label}
            </Link>
          ))}
        </nav>
        <div className="border-t border-soft p-4 text-sm">
          <p className="truncate font-medium">{session.displayName}</p>
          <p className="truncate text-muted">@{session.username}</p>
          <button onClick={logout} disabled={leaving} className="mt-3 w-full rounded-xl border border-soft px-3 py-2 hover:bg-black/5 dark:hover:bg-white/5">
            {leaving ? "Đang đăng xuất…" : "Đăng xuất"}
          </button>
        </div>
      </aside>
      {menu && <div className="fixed inset-0 z-30 bg-black/30 lg:hidden" onClick={() => setMenu(false)} aria-hidden />}
      <div className="min-w-0">
        <header className="surface sticky top-0 z-20 flex items-center gap-3 border-b border-soft px-4 py-3 lg:hidden">
          <button className="rounded-lg p-2 hover:bg-black/5" aria-label="Mở menu" aria-expanded={menu} onClick={() => setMenu(true)}>
            ☰
          </button>
          <span className="font-semibold">{area === "app" ? "Cá nhân" : "Quản trị"}</span>
        </header>
        <main id="main" className="mx-auto max-w-6xl px-4 py-6 sm:px-6">
          {children}
        </main>
      </div>
    </div>
  );
}

export function PageHeader({ title, subtitle, actions }: { title: string; subtitle?: ReactNode; actions?: ReactNode }) {
  return (
    <div className="anim-in mb-5 flex flex-wrap items-end justify-between gap-3">
      <div>
        <h1 className="text-2xl font-semibold tracking-tight">{title}</h1>
        {subtitle && <div className="mt-1 text-sm text-muted">{subtitle}</div>}
      </div>
      {actions && <div className="flex flex-wrap gap-2">{actions}</div>}
    </div>
  );
}
