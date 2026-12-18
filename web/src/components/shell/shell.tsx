"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { useState, useSyncExternalStore, type ReactNode } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { adminNav, hasAny, personalNav, ADMIN_CODES, PERSONAL_CODES, type NavItem } from "@/lib/perms";
import { request } from "@/lib/bff";
import { useSession } from "../providers";
import { IconCollapse, IconLogout, IconMenu, NAV_ICONS } from "./icons";
import { ThemeTrigger } from "../theme/theme-picker";

const COLLAPSE_KEY = "lt_nav_collapsed";
const listeners = new Set<() => void>();
const collapsedStore = {
  get: () => (typeof window !== "undefined" && window.localStorage.getItem(COLLAPSE_KEY) === "1"),
  set: (v: boolean) => {
    window.localStorage.setItem(COLLAPSE_KEY, v ? "1" : "0");
    listeners.forEach((l) => l());
  },
  subscribe: (l: () => void) => (listeners.add(l), () => listeners.delete(l)),
};

export const initials = (n: string) =>
  n
    .split(/\s+/)
    .filter(Boolean)
    .slice(-2)
    .map((x) => x[0]?.toUpperCase())
    .join("") || "?";

/**
 * Khung chung: sidebar (thu gọn được trên máy tính, nhớ lựa chọn), icon nét đồng bộ, mục đang mở nổi rõ, nút đổi Cá nhân / Quản trị,
 * avatar + đăng xuất; điện thoại: thanh trên + menu trượt + thanh điều hướng dưới (khu cá nhân).
 */
export function Shell({ area, children }: { area: "app" | "admin"; children: ReactNode }) {
  const { session } = useSession();
  const path = usePathname();
  const qc = useQueryClient();
  const [menu, setMenu] = useState(false);
  const [leaving, setLeaving] = useState(false);
  const collapsed = useSyncExternalStore(collapsedStore.subscribe, collapsedStore.get, () => false);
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
  const current = nav.find((n) => active(n.href));
  const narrow = collapsed && !menu;

  return (
    <div className={`min-h-screen lg:grid ${collapsed ? "lg:grid-cols-[76px_1fr]" : "lg:grid-cols-[252px_1fr]"} transition-[grid-template-columns] duration-200`}>
      <a href="#main" className="sr-only focus:not-sr-only focus:fixed focus:left-3 focus:top-3 focus:z-50 focus:rounded-lg focus:bg-brand-600 focus:px-3 focus:py-2 focus:text-[var(--brand-fg)]">
        Bỏ qua điều hướng
      </a>
      <aside
        className={`surface fixed inset-y-0 left-0 z-40 flex w-[252px] flex-col border-r border-soft transition-[transform,width] duration-200 lg:sticky lg:top-0 lg:h-screen lg:translate-x-0 ${
          menu ? "translate-x-0" : "-translate-x-full"
        } ${narrow ? "lg:w-[76px]" : ""}`}
        aria-label="Điều hướng chính"
      >
        <div className={`flex items-center gap-2 py-5 ${narrow ? "lg:justify-center lg:px-2" : "px-5"}`}>
          <span className="grid size-9 shrink-0 place-items-center rounded-xl bg-[var(--balance)] font-bold text-white">L</span>
          <span className={`text-lg font-semibold ${narrow ? "lg:hidden" : ""}`}>LinTin</span>
          <button
            type="button"
            onClick={() => collapsedStore.set(!collapsed)}
            className={`ml-auto hidden rounded-lg p-1.5 text-muted hover:bg-black/5 dark:hover:bg-white/10 lg:block ${narrow ? "lg:hidden" : ""}`}
            aria-label="Thu gọn thanh bên"
            title="Thu gọn thanh bên"
          >
            <IconCollapse />
          </button>
        </div>
        {narrow && (
          <button type="button" onClick={() => collapsedStore.set(false)} className="mx-auto mb-3 hidden rounded-lg p-2 text-muted hover:bg-black/5 dark:hover:bg-white/10 lg:block" aria-label="Mở rộng thanh bên" title="Mở rộng thanh bên">
            <IconCollapse className="size-5 rotate-180" />
          </button>
        )}
        {canApp && canAdmin && (
          <div className={`mx-4 mb-3 grid grid-cols-2 rounded-xl surface-2 p-1 text-sm ${narrow ? "lg:hidden" : ""}`} role="group" aria-label="Khu vực">
            <Link aria-current={area === "app" ? "page" : undefined} href="/app" className={`rounded-lg px-2 py-1.5 text-center transition-colors ${area === "app" ? "surface font-medium shadow-sm" : "text-muted"}`}>
              Cá nhân
            </Link>
            <Link aria-current={area === "admin" ? "page" : undefined} href="/admin" className={`rounded-lg px-2 py-1.5 text-center transition-colors ${area === "admin" ? "surface font-medium shadow-sm" : "text-muted"}`}>
              Quản trị
            </Link>
          </div>
        )}
        <nav className="flex flex-1 flex-col gap-1 overflow-y-auto px-3">
          {nav.map((n) => (
            <NavLink key={n.href} n={n} active={active(n.href)} narrow={narrow} onClick={() => setMenu(false)} />
          ))}
          {narrow && canApp && canAdmin && (
            <Link href={area === "app" ? "/admin" : "/app"} className="mt-2 hidden rounded-xl px-2 py-2 text-center text-xs text-muted hover:bg-black/5 lg:block" title={area === "app" ? "Sang Quản trị" : "Sang Cá nhân"}>
              {area === "app" ? "QT" : "CN"}
            </Link>
          )}
        </nav>
        <div className={`flex items-center gap-3 border-t border-soft p-4 text-sm ${narrow ? "lg:flex-col lg:px-2" : ""}`}>
          <span className="grid size-9 shrink-0 place-items-center rounded-full bg-brand-500/15 text-sm font-semibold text-brand-600 dark:text-brand-100" title={session.displayName} aria-hidden>
            {initials(session.displayName)}
          </span>
          <div className={`min-w-0 flex-1 ${narrow ? "lg:hidden" : ""}`}>
            <p className="truncate font-medium">{session.displayName}</p>
            <p className="truncate text-muted">@{session.username}</p>
          </div>
          <button onClick={logout} disabled={leaving} className="grid size-10 place-items-center rounded-xl border border-soft hover:bg-black/5 dark:hover:bg-white/5" aria-label={leaving ? "Đang đăng xuất" : "Đăng xuất"} title="Đăng xuất">
            <IconLogout />
          </button>
        </div>
      </aside>
      {menu && <div className="fixed inset-0 z-30 bg-black/30 lg:hidden" onClick={() => setMenu(false)} aria-hidden />}
      <div className="min-w-0">
        <header className="surface sticky top-0 z-20 flex items-center gap-2.5 border-b border-soft px-3 py-2.5 lg:hidden">
          <button className="grid size-11 shrink-0 place-items-center rounded-lg hover:bg-black/5 dark:hover:bg-white/10" aria-label="Mở menu" aria-expanded={menu} onClick={() => setMenu(true)}>
            <IconMenu />
          </button>
          <span className="min-w-0 flex-1 truncate font-semibold">{current?.label ?? (area === "app" ? "Cá nhân" : "Quản trị")}</span>
          {canApp && canAdmin && (
            <Link href={area === "app" ? "/admin" : "/app"} className="rounded-lg px-2 py-1.5 text-sm text-muted hover:bg-black/5 dark:hover:bg-white/10">
              {area === "app" ? "Quản trị" : "Cá nhân"}
            </Link>
          )}
          <ThemeTrigger compact />
        </header>
        <main id="main" className={`mx-auto max-w-[1440px] px-3 py-5 sm:px-6 lg:py-6 ${area === "app" ? "pb-24 lg:pb-6" : ""}`}>
          {children}
        </main>
        {area === "app" && (
          <nav className="surface fixed inset-x-0 bottom-0 z-20 grid grid-cols-4 border-t border-soft pb-[env(safe-area-inset-bottom)] lg:hidden" aria-label="Điều hướng nhanh">
            {nav.slice(0, 4).map((n) => {
              const I = NAV_ICONS[n.icon];
              const on = active(n.href);
              return (
                <Link key={n.href} href={n.href} aria-current={on ? "page" : undefined} className={`flex min-h-14 flex-col items-center justify-center gap-0.5 text-[11px] ${on ? "font-medium text-[var(--balance)] dark:text-brand-100" : "text-muted"}`}>
                  <I className="size-5" />
                  <span className="max-w-full truncate px-1">{n.label}</span>
                </Link>
              );
            })}
          </nav>
        )}
      </div>
    </div>
  );
}

function NavLink({ n, active, narrow, onClick }: { n: NavItem; active: boolean; narrow: boolean; onClick: () => void }) {
  const I = NAV_ICONS[n.icon];
  return (
    <Link
      href={n.href}
      onClick={onClick}
      aria-current={active ? "page" : undefined}
      title={narrow ? n.label : undefined}
      className={`relative flex min-h-11 items-center gap-3 rounded-xl px-3 transition-colors ${narrow ? "lg:justify-center lg:px-0" : ""} ${
        active ? "bg-[var(--brand-50)] font-medium text-[var(--color-brand-600)] dark:bg-white/10 dark:text-[var(--color-brand-100)]" : "text-[var(--text)] hover:bg-black/5 dark:hover:bg-white/5"
      }`}
    >
      {active && <span className="absolute left-0 top-2 bottom-2 w-1 rounded-full bg-[var(--color-brand-600)]" aria-hidden />}
      <I className="size-5 shrink-0" />
      <span className={narrow ? "lg:sr-only" : ""}>{n.label}</span>
    </Link>
  );
}

export function PageHeader({ title, subtitle, actions }: { title: string; subtitle?: ReactNode; actions?: ReactNode }) {
  return (
    <div className="anim-in mb-5 flex flex-wrap items-start justify-between gap-3 lg:flex-nowrap lg:items-center">
      <div className="min-w-0 flex-1">
        <h1 className="text-[26px] leading-tight font-semibold tracking-tight sm:text-[28px]">{title}</h1>
        {subtitle && <div className="mt-1 text-sm text-muted">{subtitle}</div>}
      </div>
      <div className="flex shrink-0 flex-wrap items-center gap-2">
        {actions}
        <div className="hidden lg:block">
          <ThemeTrigger />
        </div>
      </div>
    </div>
  );
}
