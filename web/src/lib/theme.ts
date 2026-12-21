export const THEME_COOKIE = "lt_theme_v3";

export type ThemePalette = "iris" | "turquoise" | "midnight" | "pastel-pink" | "ocean";
export type ThemeMode = "system" | "light" | "dark";

export interface ThemePref {
  palette: ThemePalette;
  mode: ThemeMode;
  customHex: string | null;
}

/** Mặc định V4: Tím Iris · Sáng. Lựa chọn đã lưu (cookie) luôn được giữ nguyên. */
export const DEFAULT_THEME: ThemePref = {
  palette: "iris",
  mode: "light",
  customHex: null,
};

/** Khoá cũ → khoá mới (chỉ đọc; không ghi đè cookie người dùng đã lưu). "lavender" (Tím lavender V3) hiển thị thành Tím Iris. */
export const LEGACY_PALETTES: Readonly<Record<string, ThemePalette>> = { lavender: "iris" };

export interface PaletteMeta {
  id: ThemePalette;
  name: string;
  description: string;
  /** Nút chính / màu nhấn ở chế độ sáng. */
  lightAccent: string;
  /** Cột thu (biểu đồ) ở chế độ sáng. */
  bar: string;
  /** Thanh bên tối (cả hai chế độ). */
  nav: string;
  /** Màu nhấn + cột thu ở chế độ tối. */
  darkAccent: string;
  lightBg: string;
  darkBg: string;
  lightBalance: string;
  darkBalance: string;
}

/** Bảng themes của mẫu LinTin_Web_V4_Preview.html: [tên, nhấn, cột, thanh bên, nền, nhấn tối]. */
export const PALETTES: readonly PaletteMeta[] = [
  { id: "iris", name: "Tím Iris", description: "Mặc định · Thanh lịch, hiện đại", lightAccent: "#6748C9", bar: "#8768EB", nav: "#201C38", darkAccent: "#BCA9FF", lightBg: "#F5F5FB", darkBg: "#12131F", lightBalance: "#292351", darkBalance: "#292351" },
  { id: "turquoise", name: "Ngọc lam", description: "Dịu mắt · Cân bằng", lightAccent: "#087563", bar: "#139B85", nav: "#112F31", darkAccent: "#67E7CA", lightBg: "#F2F7F5", darkBg: "#12131F", lightBalance: "#112F31", darkBalance: "#112F31" },
  { id: "midnight", name: "Midnight", description: "Xanh đêm · Tập trung cao", lightAccent: "#3650B4", bar: "#5878E7", nav: "#101B36", darkAccent: "#A1BAFF", lightBg: "#F0F4FC", darkBg: "#12131F", lightBalance: "#101B36", darkBalance: "#101B36" },
  { id: "pastel-pink", name: "Hồng pastel", description: "Ấm áp · Nhẹ nhàng", lightAccent: "#AC3C70", bar: "#D9699C", nav: "#3B2036", darkAccent: "#FFABD2", lightBg: "#FFF5F9", darkBg: "#12131F", lightBalance: "#3B2036", darkBalance: "#3B2036" },
  { id: "ocean", name: "Xanh biển", description: "Khoáng đạt · Sáng rõ", lightAccent: "#10699E", bar: "#298ECB", nav: "#102D44", darkAccent: "#8AD7FF", lightBg: "#F2F8FC", darkBg: "#12131F", lightBalance: "#102D44", darkBalance: "#102D44" },
] as const;

export const THEME_MODES: readonly { id: ThemeMode; label: string }[] = [
  { id: "light", label: "Sáng" },
  { id: "dark", label: "Tối" },
  { id: "system", label: "Theo thiết bị" },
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
    const key = parts[1] ?? "";
    const palette = PALETTE_SET.has(key) ? (key as ThemePalette) : (LEGACY_PALETTES[key] ?? DEFAULT_THEME.palette);
    const mode = MODE_SET.has(parts[2] ?? "") ? (parts[2] as ThemeMode) : DEFAULT_THEME.mode;
    const customHex = normalizeHex(parts[3]);
    return { palette, mode, customHex };
  } catch {
    return DEFAULT_THEME;
  }
}

export function serializeThemeCookie(pref: ThemePref): string {
  const palette = PALETTE_SET.has(pref.palette) ? pref.palette : (LEGACY_PALETTES[pref.palette] ?? DEFAULT_THEME.palette);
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
    "--brand-50": tint,
    "--brand-100": effectiveMode === "light" ? mixHex(norm, "#FFFFFF", 0.22) : mixHex(norm, "#FFFFFF", 0.82),
    "--brand-500": btnBg,
    "--brand-600": btnBg,
    "--brand-700": btnHover,
    "--brand-fg": btnFg,
    "--balance": balance,
    "--balance-end": mixHex(balance, "#000000", 0.82),
    "--focus-ring": btnBg,
    "--bar": effectiveMode === "light" ? mixHex(norm, "#FFFFFF", 0.82) : btnBg,
    "--hero": norm,
  };
}

/**
 * Script nhỏ chạy đồng bộ trước khi vẽ giao diện (chỉ đọc cookie lt_theme_v3, không dùng giá trị chưa kiểm tra).
 */
export const THEME_INIT_SCRIPT = `(() => {
  try {
    var m = document.cookie.match(/(?:^|; )lt_theme_v3=([^;]+)/);
    var p = "iris", mode = "light", hex = null;
    if (m) {
      var parts = decodeURIComponent(m[1]).split("|");
      if (parts[0] === "v1") {
        if (/^(iris|turquoise|midnight|pastel-pink|ocean)$/.test(parts[1] || "")) p = parts[1];
        else if (parts[1] === "lavender") p = "iris";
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
      iris: "#F5F5FB",
      turquoise: "#F2F7F5",
      midnight: "#F0F4FC",
      "pastel-pink": "#FFF5F9",
      ocean: "#F2F8FC"
    };
    var meta = document.querySelector('meta[name="theme-color"]');
    if (meta && colors[p]) meta.setAttribute("content", eff === "dark" ? "#12131F" : colors[p]);
  } catch (e) {}
})();`;
