export const THEME_COOKIE = "lt_theme_v3";

export type ThemePalette = "turquoise" | "midnight" | "pastel-pink" | "lavender" | "ocean";
export type ThemeMode = "system" | "light" | "dark";

export interface ThemePref {
  palette: ThemePalette;
  mode: ThemeMode;
  customHex: string | null;
}

export const DEFAULT_THEME: ThemePref = {
  palette: "turquoise",
  mode: "system",
  customHex: null,
};

export interface PaletteMeta {
  id: ThemePalette;
  name: string;
  description: string;
  lightAccent: string;
  darkAccent: string;
  lightBg: string;
  darkBg: string;
  lightBalance: string;
  darkBalance: string;
}

export const PALETTES: readonly PaletteMeta[] = [
  {
    id: "turquoise",
    name: "Ngọc lam",
    description: "Mặc định · Dịu mắt, cân bằng",
    lightAccent: "#087565",
    darkAccent: "#5EE4C2",
    lightBg: "#F3F7F6",
    darkBg: "#0C1919",
    lightBalance: "#0B4845",
    darkBalance: "#0E5A55",
  },
  {
    id: "midnight",
    name: "Midnight",
    description: "Xanh đêm · Tập trung cao",
    lightAccent: "#385BC2",
    darkAccent: "#9DBAFF",
    lightBg: "#F2F5FC",
    darkBg: "#090F20",
    lightBalance: "#172E60",
    darkBalance: "#172E60",
  },
  {
    id: "pastel-pink",
    name: "Hồng pastel",
    description: "Ấm áp · Nhẹ nhàng",
    lightAccent: "#A6366B",
    darkAccent: "#FFABCF",
    lightBg: "#FFF5F9",
    darkBg: "#21141F",
    lightBalance: "#733152",
    darkBalance: "#733152",
  },
  {
    id: "lavender",
    name: "Tím lavender",
    description: "Thanh lịch · Hiện đại",
    lightAccent: "#6947BC",
    darkAccent: "#C7B3FF",
    lightBg: "#F7F5FC",
    darkBg: "#181428",
    lightBalance: "#473278",
    darkBalance: "#473278",
  },
  {
    id: "ocean",
    name: "Xanh biển",
    description: "Khoáng đạt · Sáng rõ",
    lightAccent: "#0868A1",
    darkAccent: "#88D5FF",
    lightBg: "#F1F8FC",
    darkBg: "#0A1824",
    lightBalance: "#103F60",
    darkBalance: "#103F60",
  },
] as const;

export const THEME_MODES: readonly { id: ThemeMode; label: string }[] = [
  { id: "system", label: "Theo thiết bị" },
  { id: "light", label: "Sáng" },
  { id: "dark", label: "Tối" },
] as const;

const PALETTE_SET = new Set<string>(PALETTES.map((p) => p.id));
const MODE_SET = new Set<string>(["system", "light", "dark"]);
const HEX_RE = /^#[0-9a-fA-F]{6}$/;

export function isValidHex(v: string | null | undefined): v is string {
  return typeof v === "string" && HEX_RE.test(v.trim());
}

export function normalizeHex(v: string | null | undefined): string | null {
  if (!isValidHex(v)) return null;
  return v.trim().toUpperCase();
}

export function parseThemeCookie(raw?: string | null): ThemePref {
  if (!raw) return DEFAULT_THEME;
  try {
    const decoded = decodeURIComponent(raw.trim());
    const parts = decoded.split("|");
    if (parts[0] !== "v1") return DEFAULT_THEME;
    const palette = PALETTE_SET.has(parts[1] ?? "") ? (parts[1] as ThemePalette) : DEFAULT_THEME.palette;
    const mode = MODE_SET.has(parts[2] ?? "") ? (parts[2] as ThemeMode) : DEFAULT_THEME.mode;
    const customHex = normalizeHex(parts[3]);
    return { palette, mode, customHex };
  } catch {
    return DEFAULT_THEME;
  }
}

export function serializeThemeCookie(pref: ThemePref): string {
  const palette = PALETTE_SET.has(pref.palette) ? pref.palette : DEFAULT_THEME.palette;
  const mode = MODE_SET.has(pref.mode) ? pref.mode : DEFAULT_THEME.mode;
  const hex = normalizeHex(pref.customHex);
  return hex ? `v1|${palette}|${mode}|${hex}` : `v1|${palette}|${mode}`;
}

export function getPaletteMeta(id: ThemePalette): PaletteMeta {
  return PALETTES.find((p) => p.id === id) ?? PALETTES[0]!;
}

function hexToRgb(hex: string): [number, number, number] {
  const n = parseInt(hex.slice(1), 16);
  return [(n >> 16) & 255, (n >> 8) & 255, n & 255];
}

function rgbToHex(r: number, g: number, b: number): string {
  const clamp = (x: number) => Math.max(0, Math.min(255, Math.round(x)));
  return `#${[clamp(r), clamp(g), clamp(b)].map((x) => x.toString(16).padStart(2, "0")).join("")}`;
}

function mixHex(a: string, b: string, weightA: number): string {
  const [ar, ag, ab] = hexToRgb(a);
  const [br, bg, bb] = hexToRgb(b);
  return rgbToHex(ar * weightA + br * (1 - weightA), ag * weightA + bg * (1 - weightA), ab * weightA + bb * (1 - weightA));
}

function relativeLuminance(hex: string): number {
  const [r, g, b] = hexToRgb(hex).map((c) => {
    const s = c / 255;
    return s <= 0.03928 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * r! + 0.7152 * g! + 0.0722 * b!;
}

/** Tính màu nút, focus và thẻ số dư từ màu HEX tuỳ chọn (#RRGGBB) để luôn đạt tương phản >= 4.5:1. */
export function computeCustomHexVars(hex: string, effectiveMode: "light" | "dark"): Record<string, string> {
  const norm = normalizeHex(hex);
  if (!norm) return {};
  const lum = relativeLuminance(norm);
  // Nút chính: nếu màu quá sáng trên nền sáng, làm tối nhẹ; trên nền tối, làm sáng nhẹ nếu quá tối
  let btnBg = norm;
  if (effectiveMode === "light" && lum > 0.35) {
    btnBg = mixHex(norm, "#000000", 0.62);
  } else if (effectiveMode === "dark" && lum < 0.25) {
    btnBg = mixHex(norm, "#FFFFFF", 0.55);
  }
  const btnLum = relativeLuminance(btnBg);
  const btnFg = btnLum > 0.36 ? "#0B1215" : "#FFFFFF";
  const btnHover = btnLum > 0.36 ? mixHex(btnBg, "#FFFFFF", 0.85) : mixHex(btnBg, "#000000", 0.84);
  const balance = effectiveMode === "light" ? mixHex(norm, "#071318", 0.55) : mixHex(norm, "#0B1822", 0.62);
  const tint = effectiveMode === "light" ? mixHex(norm, "#FFFFFF", 0.14) : mixHex(norm, "#000000", 0.28);

  return {
    "--color-brand-50": tint,
    "--color-brand-100": effectiveMode === "light" ? mixHex(norm, "#FFFFFF", 0.22) : mixHex(norm, "#FFFFFF", 0.82),
    "--color-brand-500": btnBg,
    "--color-brand-600": btnBg,
    "--color-brand-700": btnHover,
    "--brand-fg": btnFg,
    "--balance": balance,
    "--balance-end": mixHex(balance, "#000000", 0.82),
    "--focus-ring": btnBg,
  };
}

/**
 * Script nhỏ chạy đồng bộ trước khi vẽ giao diện (chỉ đọc cookie lt_theme_v3, không dùng giá trị chưa kiểm tra).
 */
export const THEME_INIT_SCRIPT = `(() => {
  try {
    var m = document.cookie.match(/(?:^|; )lt_theme_v3=([^;]+)/);
    var p = "turquoise", mode = "system", hex = null;
    if (m) {
      var parts = decodeURIComponent(m[1]).split("|");
      if (parts[0] === "v1") {
        if (/^(turquoise|midnight|pastel-pink|lavender|ocean)$/.test(parts[1] || "")) p = parts[1];
        if (/^(system|light|dark)$/.test(parts[2] || "")) mode = parts[2];
        if (/^#[0-9a-fA-F]{6}$/.test(parts[3] || "")) hex = parts[3].toUpperCase();
      }
    }
    var sysDark = window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches;
    var eff = mode === "system" ? (sysDark ? "dark" : "light") : mode;
    var el = document.documentElement;
    el.setAttribute("data-theme", p);
    el.setAttribute("data-mode", mode);
    el.setAttribute("data-effective-mode", eff);
    var colors = {
      turquoise: { light: "#F3F7F6", dark: "#0C1919" },
      midnight: { light: "#F2F5FC", dark: "#090F20" },
      "pastel-pink": { light: "#FFF5F9", dark: "#21141F" },
      lavender: { light: "#F7F5FC", dark: "#181428" },
      ocean: { light: "#F1F8FC", dark: "#0A1824" }
    };
    var meta = document.querySelector('meta[name="theme-color"]');
    if (meta && colors[p]) meta.setAttribute("content", colors[p][eff]);
  } catch (e) {}
})();`;

