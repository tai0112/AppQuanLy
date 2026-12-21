"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { createContext, useCallback, useContext, useEffect, useMemo, useState, useSyncExternalStore, type ReactNode } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { ADMIN_CODES, bottomNav, buildNav, hasAny, type NavItem } from "@/lib/perms";
import { request } from "@/lib/bff";
import { useSession } from "../providers";
import { Icon, IconLogout, NAV_ICONS } from "./icons";
import { ThemeTrigger } from "../theme/theme-picker";
import { useTheme } from "../theme/theme-provider";

/** Trạng thái nhỏ lưu trên máy (localStorage / sessionStorage) đọc bằng useSyncExternalStore — không lệch khi hydrate. */
function storedFlag(key: string, storage: "local" | "session") {
  const listeners = new Set<() => void>();
  const store = () => (typeof window === "undefined" ? null : storage === "local" ? window.localStorage : window.sessionStorage);
  return {
    get: () => store()?.getItem(key) === "1",
    set: (v: boolean) => {
      try {
        store()?.setItem(key, v ? "1" : "0");
      } catch {
        /* chế độ riêng tư: chỉ giữ trong phiên */
      }
      listeners.forEach((l) => l());
    },
    subscribe: (l: () => void) => (listeners.add(l), () => listeners.delete(l)),
  };
}

const collapsedStore = storedFlag("lt_nav_collapsed", "local");
/** Che số tiền: giữ trong phiên trình duyệt (tab), áp dụng cho mọi trang tài chính. */
const maskStore = storedFlag("lt_mask_amounts", "session");
const adminOpenStore = storedFlag("lt_nav_admin_open", "local");

export function useMask(): [boolean, (v: boolean) => void] {
  const v = useSyncExternalStore(maskStore.subscribe, maskStore.get, () => false);
  return [v, maskStore.set];
}

const ShellCtx = createContext<{ openMenu: () => void } | null>(null);

export const initials = (n: string) =>
  n
    .split(/\s+/)
    .filter(Boolean)
    .slice(-2)
    .map((x) => x[0]?.toUpperCase())
    .join("") || "?";

function Logo() {
  return (
    <svg width="38" height="38" viewBox="0 0 38 38" aria-hidden className="shrink-0">
      <rect width="38" height="38" rx="13" fill="#916ef9" />
      <path d="M11 9v18h16" stroke="white" strokeWidth="5" strokeLinejoin="round" strokeLinecap="round" fill="none" />
      <path d="M18 18l4-5 4 4 5-7" stroke="#ffcf9f" strokeWidth="3" fill="none" strokeLinecap="round" />
    </svg>
  );
}

/**
 * Khung V4 dùng chung khu cá nhân + quản trị: thanh bên tối 236 px (thu gọn 80 px, nhớ lựa chọn), ≤ 1100 px thành menu trượt,
 * ≤ 620 px thêm thanh dưới (Trang chủ / Giao dịch / Phân tích / Tài khoản / Menu theo quyền). Nhóm Tài chính · Kế hoạch · Quản trị;
 * mục quản trị hệ thống (vai trò, nhật ký API, chuỗi đăng bài …) nằm trong nhóm mở rộng.
 */
export function Shell({ children }: { area: "app" | "admin"; children: ReactNode }) {
  const { session } = useSession();
  const { openPicker } = useTheme();
  const path = usePathname();
  const qc = useQueryClient();
  const [menu, setMenu] = useState(false);
  const [leaving, setLeaving] = useState(false);
  const collapsed = useSyncExternalStore(collapsedStore.subscribe, collapsedStore.get, () => false);
  const adminOpenSaved = useSyncExternalStore(adminOpenStore.subscribe, adminOpenStore.get, () => false);
  const groups = useMemo(() => buildNav(session.codes), [session.codes]);
  const bottom = useMemo(() => bottomNav(session.codes), [session.codes]);

  // Trang dữ liệu của một người dùng (/admin/users/{id}/data) thuộc luồng "Thu chi người dùng", không phải quản lý tài khoản
  const userData = /^\/admin\/users\/[^/]+\/data$/.test(path);
  const active = useCallback(
    (href: string) =>
      userData ? href === "/admin/finance" : href === "/app" || href === "/admin" ? path === href : path === href || path.startsWith(href + "/"),
    [path, userData],
  );
  const moreActive = groups.some((g) => g.more?.some((n) => active(n.href)));
  const adminOpen = adminOpenSaved || moreActive;

  useEffect(() => {
    if (!menu) return;
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && setMenu(false);
    document.addEventListener("keydown", onKey);
    return () => document.removeEventListener("keydown", onKey);
  }, [menu]);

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

  const close = () => setMenu(false);
  const isAdminUser = hasAny(session.codes, ADMIN_CODES);
  const ctx = useMemo(() => ({ openMenu: () => setMenu(true) }), []);

  return (
    <ShellCtx.Provider value={ctx}>
      <div className="v4-shell" data-collapsed={collapsed || undefined} data-open={menu || undefined}>
        <a href="#main" className="sr-only focus:not-sr-only focus:fixed focus:left-3 focus:top-3 focus:z-50 focus:rounded-lg focus:bg-brand-600 focus:px-3 focus:py-2 focus:text-[var(--brand-fg)]">
          Bỏ qua điều hướng
        </a>
        <aside className="v4-aside" aria-label="Điều hướng chính">
          <div className="v4-brand">
            <Logo />
            <span className="v4-label">LinTin</span>
            <button type="button" className="v4-fold" onClick={() => collapsedStore.set(!collapsed)} aria-label={collapsed ? "Mở rộng thanh bên" : "Thu gọn thanh bên"} title={collapsed ? "Mở rộng thanh bên" : "Thu gọn thanh bên"} aria-pressed={collapsed}>
              <Icon name="panel" />
            </button>
          </div>
          <nav aria-label="Chức năng">
            {groups.map((g) => (
              <div key={g.key} role="group" aria-labelledby={`nav-g-${g.key}`}>
                <div className="v4-group" id={`nav-g-${g.key}`}>
                  {g.title}
                </div>
                {g.items.map((n) => (
                  <NavLink key={n.href} n={n} active={active(n.href)} onClick={close} />
                ))}
                {!!g.more?.length && (
                  <>
                    <button type="button" className="v4-nav" aria-expanded={adminOpen} onClick={() => adminOpenStore.set(!adminOpen)} title="Quản trị hệ thống">
                      <NavIcon name="shield" />
                      <span className="v4-label">Quản trị hệ thống</span>
                      <Icon name="right" size={15} className={`v4-label ml-auto transition-transform ${adminOpen ? "rotate-90" : ""}`} />
                    </button>
                    {adminOpen && (
                      <div className="v4-sub">
                        {g.more.map((n) => (
                          <NavLink key={n.href} n={n} active={active(n.href)} onClick={close} />
                        ))}
                      </div>
                    )}
                  </>
                )}
              </div>
            ))}
          </nav>
          <div className="v4-navfoot">
            <button type="button" className="v4-nav" onClick={() => (close(), openPicker())} title="Giao diện" data-testid="theme-trigger-nav">
              <Icon name="paint" />
              <span className="v4-label">Giao diện</span>
            </button>
            <div className="v4-profile">
              <span className="v4-avatar" aria-hidden title={session.displayName}>
                {initials(session.displayName)}
              </span>
              <span className="v4-label min-w-0 flex-1">
                <b className="block truncate">{session.displayName}</b>
                <small className="block truncate">{isAdminUser ? "Quản trị viên" : `@${session.username}`}</small>
              </span>
              <button type="button" onClick={logout} disabled={leaving} className="v4-fold" aria-label={leaving ? "Đang đăng xuất" : "Đăng xuất"} title="Đăng xuất">
                <IconLogout className="size-[18px]" />
              </button>
            </div>
          </div>
        </aside>
        <button type="button" className="v4-scrim" aria-label="Đóng menu" tabIndex={menu ? 0 : -1} onClick={close} />
        <main id="main" className="v4-main">
          <div className="v4-inner">{children}</div>
        </main>
        <nav className="v4-footnav" aria-label="Điều hướng nhanh">
          {bottom.map((n) => {
            const on = active(n.href);
            return (
              <Link key={n.href} href={n.href} aria-current={on ? "page" : undefined} data-active={on || undefined}>
                <NavIcon name={n.icon} />
                <span>{n.short ?? n.label}</span>
              </Link>
            );
          })}
          <button type="button" onClick={() => setMenu(true)} aria-expanded={menu}>
            <Icon name="menu" />
            <span>Menu</span>
          </button>
        </nav>
      </div>
    </ShellCtx.Provider>
  );
}

function NavIcon({ name }: { name: NavItem["icon"] }) {
  const I = NAV_ICONS[name];
  return <I className="size-5 shrink-0" />;
}

function NavLink({ n, active, onClick }: { n: NavItem; active: boolean; onClick: () => void }) {
  return (
    <Link href={n.href} onClick={onClick} aria-current={active ? "page" : undefined} title={n.label} className="v4-nav" data-active={active || undefined}>
      <NavIcon name={n.icon} />
      <span className="v4-label">{n.label}</span>
    </Link>
  );
}

/**
 * Thanh trên V4 của từng trang: (nút menu khi ≤ 1100 px) tiêu đề + người đang xem; công cụ: kỳ, tìm kiếm, ẩn số, giao diện, nút chính.
 * actions: trước nút Giao diện; primary: sau cùng (vd "Thêm giao dịch").
 */
export function PageHeader({ title, subtitle, actions, primary, theme = true }: { title: string; subtitle?: ReactNode; actions?: ReactNode; primary?: ReactNode; theme?: boolean }) {
  const shell = useContext(ShellCtx);
  return (
    <header className="v4-header anim-in">
      <div className="v4-headerinfo">
        {shell && (
          <button type="button" className="v4-icon v4-mobile" aria-label="Mở menu" onClick={shell.openMenu}>
            <Icon name="menu" />
          </button>
        )}
        <div className="min-w-0">
          <h1>{title}</h1>
          {subtitle && <div className="v4-sub-title">{subtitle}</div>}
        </div>
      </div>
      <div className="v4-tools">
        {actions}
        {theme && <ThemeTrigger compact />}
        {primary}
      </div>
    </header>
  );
}

/** Nút biểu tượng 42×42 của thanh công cụ. */
export function ToolIcon({ icon, label, onClick, pressed, testId }: { icon: Parameters<typeof Icon>[0]["name"]; label: string; onClick: () => void; pressed?: boolean; testId?: string }) {
  return (
    <button type="button" className="v4-icon" aria-label={label} title={label} onClick={onClick} aria-pressed={pressed} data-testid={testId}>
      <Icon name={icon} />
    </button>
  );
}

/** Nút ẩn / hiện số tiền (dùng chung thanh trên + thẻ số dư). */
export function MaskToggle({ className = "v4-icon", testId = "toggle-hide-amounts" }: { className?: string; testId?: string }) {
  const [hidden, setHidden] = useMask();
  return (
    <button type="button" className={className} onClick={() => setHidden(!hidden)} aria-pressed={hidden} aria-label={hidden ? "Hiện số tiền" : "Ẩn số tiền"} title={hidden ? "Hiện số tiền" : "Ẩn số tiền"} data-testid={testId}>
      <Icon name={hidden ? "off" : "eye"} />
    </button>
  );
}
