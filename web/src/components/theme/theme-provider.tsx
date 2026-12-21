"use client";

import { createContext, useCallback, useContext, useEffect, useMemo, useState, useSyncExternalStore, type ReactNode } from "react";
import {
  computeCustomHexVars,
  DEFAULT_THEME,
  getPaletteMeta,
  serializeThemeCookie,
  THEME_COOKIE,
  type ThemePref,
} from "@/lib/theme";

interface ThemeContextValue {
  saved: ThemePref;
  active: ThemePref;
  effectiveMode: "light" | "dark";
  pickerOpen: boolean;
  cookieBlocked: boolean;
  openPicker: () => void;
  closePicker: () => void;
  previewTheme: (next: ThemePref) => void;
  applyTheme: (next: ThemePref) => void;
  cancelPreview: () => void;
}

const ThemeCtx = createContext<ThemeContextValue | null>(null);

const CUSTOM_VAR_KEYS = [
  // Khoá cũ (V3) — vẫn gỡ nếu còn sót trên phần tử gốc
  "--color-brand-50",
  "--color-brand-100",
  "--color-brand-500",
  "--color-brand-600",
  "--color-brand-700",
  "--brand-50",
  "--brand-100",
  "--brand-500",
  "--brand-600",
  "--brand-700",
  "--brand-fg",
  "--balance",
  "--balance-end",
  "--focus-ring",
  "--bar",
  "--hero",
];

function applyDomTheme(pref: ThemePref, sysDark: boolean): "light" | "dark" {
  const eff: "light" | "dark" = pref.mode === "system" ? (sysDark ? "dark" : "light") : pref.mode;
  if (typeof document === "undefined") return eff;
  const el = document.documentElement;
  el.setAttribute("data-theme", pref.palette);
  el.setAttribute("data-mode", pref.mode);
  el.setAttribute("data-effective-mode", eff);

  if (pref.customHex) {
    const vars = computeCustomHexVars(pref.customHex, eff);
    for (const [k, v] of Object.entries(vars)) el.style.setProperty(k, v);
  } else {
    for (const k of CUSTOM_VAR_KEYS) el.style.removeProperty(k);
  }

  const meta = getPaletteMeta(pref.palette);
  const themeColor = eff === "dark" ? meta.darkBg : meta.lightBg;
  el.style.colorScheme = eff;
  let tag = document.querySelector('meta[name="theme-color"]');
  if (!tag) {
    tag = document.createElement("meta");
    tag.setAttribute("name", "theme-color");
    document.head.appendChild(tag);
  }
  tag.setAttribute("content", themeColor);
  return eff;
}

function writeThemeCookie(pref: ThemePref): boolean {
  if (typeof document === "undefined") return false;
  const val = encodeURIComponent(serializeThemeCookie(pref));
  const secure = typeof window !== "undefined" && window.location.protocol === "https:" ? "; Secure" : "";
  document.cookie = `${THEME_COOKIE}=${val}; Path=/; Max-Age=31536000; SameSite=Lax${secure}`;
  return document.cookie.includes(`${THEME_COOKIE}=`);
}

function subscribeSysDark(cb: () => void) {
  if (typeof window === "undefined" || !window.matchMedia) return () => {};
  const mq = window.matchMedia("(prefers-color-scheme: dark)");
  mq.addEventListener("change", cb);
  return () => mq.removeEventListener("change", cb);
}

function getSysDark() {
  if (typeof window === "undefined" || !window.matchMedia) return false;
  return window.matchMedia("(prefers-color-scheme: dark)").matches;
}

export function ThemeProvider({ initialTheme = DEFAULT_THEME, children }: { initialTheme?: ThemePref; children: ReactNode }) {
  const [saved, setSaved] = useState<ThemePref>(initialTheme);
  const [draft, setDraft] = useState<ThemePref | null>(null);
  const [pickerOpen, setPickerOpen] = useState(false);
  const [cookieBlocked, setCookieBlocked] = useState(false);
  const sysDark = useSyncExternalStore(subscribeSysDark, getSysDark, () => false);

  const active = draft ?? saved;
  const effectiveMode: "light" | "dark" = active.mode === "system" ? (sysDark ? "dark" : "light") : active.mode;

  useEffect(() => {
    applyDomTheme(active, sysDark);
  }, [active, sysDark]);

  const openPicker = useCallback(() => {
    setDraft(saved);
    setPickerOpen(true);
  }, [saved]);

  const cancelPreview = useCallback(() => {
    setDraft(null);
    setPickerOpen(false);
  }, []);

  const previewTheme = useCallback((next: ThemePref) => {
    setDraft(next);
  }, []);

  const applyTheme = useCallback((next: ThemePref) => {
    setSaved(next);
    setDraft(null);
    setPickerOpen(false);
    const ok = writeThemeCookie(next);
    setCookieBlocked(!ok);
  }, []);

  const value = useMemo<ThemeContextValue>(
    () => ({
      saved,
      active,
      effectiveMode,
      pickerOpen,
      cookieBlocked,
      openPicker,
      closePicker: cancelPreview,
      previewTheme,
      applyTheme,
      cancelPreview,
    }),
    [saved, active, effectiveMode, pickerOpen, cookieBlocked, openPicker, cancelPreview, previewTheme, applyTheme],
  );

  return <ThemeCtx.Provider value={value}>{children}</ThemeCtx.Provider>;
}

export function useTheme() {
  const ctx = useContext(ThemeCtx);
  if (!ctx) throw new Error("useTheme phải dùng trong ThemeProvider");
  return ctx;
}
