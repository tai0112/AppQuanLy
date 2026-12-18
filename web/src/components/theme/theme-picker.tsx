"use client";

import { useState } from "react";
import { Drawer } from "@/components/ui/drawer";
import { Button } from "@/components/ui/button";
import { IconCheck, IconMonitor, IconMoon, IconPalette, IconSun } from "@/components/shell/icons";
import { DEFAULT_THEME, isValidHex, normalizeHex, PALETTES, THEME_MODES, type ThemeMode, type ThemePalette } from "@/lib/theme";
import { useTheme } from "./theme-provider";

const MODE_ICON = {
  system: IconMonitor,
  light: IconSun,
  dark: IconMoon,
} as const;

/**
 * Nút mở bộ chọn giao diện (dùng ở thanh trên, menu tài khoản hoặc trang đăng nhập).
 */
export function ThemeTrigger({ compact = false, className = "" }: { compact?: boolean; className?: string }) {
  const { openPicker } = useTheme();
  return (
    <Button
      type="button"
      variant="secondary"
      size="sm"
      onClick={openPicker}
      aria-label="Giao diện"
      title="Chọn giao diện & bảng màu"
      data-testid="theme-trigger"
      className={`min-h-10 gap-1.5 ${compact ? "px-2.5" : ""} ${className}`}
    >
      <IconPalette className="size-[18px] shrink-0" />
      <span className={compact ? "sr-only sm:not-sr-only" : ""}>Giao diện</span>
    </Button>
  );
}

/**
 * Ngăn chọn giao diện: xem thử trực tiếp trên trang đang mở, dùng dữ liệu minh hoạ riêng ở đầu bảng.
 * Esc / đóng / Huỷ khôi phục giao diện đã lưu; Mặc định đưa bản thử về Ngọc lam + Theo thiết bị.
 */
export function ThemePickerDrawer() {
  const { active, effectiveMode, pickerOpen, cookieBlocked, previewTheme, applyTheme, cancelPreview } = useTheme();
  const [hexInput, setHexInput] = useState(active.customHex ?? "");
  const [hexError, setHexError] = useState<string | null>(null);

  const selectPalette = (palette: ThemePalette) => {
    setHexError(null);
    setHexInput("");
    previewTheme({ ...active, palette, customHex: null });
  };

  const selectMode = (mode: ThemeMode) => {
    previewTheme({ ...active, mode });
  };

  const onResetDefault = () => {
    setHexError(null);
    setHexInput("");
    previewTheme(DEFAULT_THEME);
  };

  const onApplyHex = () => {
    const trimmed = hexInput.trim();
    if (!trimmed) {
      setHexError(null);
      previewTheme({ ...active, customHex: null });
      return;
    }
    const withHash = trimmed.startsWith("#") ? trimmed : `#${trimmed}`;
    if (!isValidHex(withHash)) {
      setHexError("Nhập đúng mã màu 6 ký tự, ví dụ #087565");
      return;
    }
    const norm = normalizeHex(withHash)!;
    setHexError(null);
    setHexInput(norm);
    previewTheme({ ...active, customHex: norm });
  };

  const handleKeyPalette = (e: React.KeyboardEvent, idx: number) => {
    if (e.key === "ArrowDown" || e.key === "ArrowRight") {
      e.preventDefault();
      const next = PALETTES[(idx + 1) % PALETTES.length]!;
      selectPalette(next.id);
    } else if (e.key === "ArrowUp" || e.key === "ArrowLeft") {
      e.preventDefault();
      const prev = PALETTES[(idx - 1 + PALETTES.length) % PALETTES.length]!;
      selectPalette(prev.id);
    }
  };

  return (
    <Drawer
      open={pickerOpen}
      onClose={cancelPreview}
      title="Giao diện"
      footer={
        <div className="flex flex-wrap items-center justify-between gap-2">
          <Button type="button" variant="ghost" size="sm" onClick={onResetDefault}>
            Mặc định
          </Button>
          <div className="flex items-center gap-2">
            <Button type="button" variant="secondary" size="sm" onClick={cancelPreview}>
              Hủy
            </Button>
            <Button type="button" size="sm" onClick={() => applyTheme(active)}>
              Áp dụng
            </Button>
          </div>
        </div>
      }
    >
      <div className="flex flex-col gap-5">
        {cookieBlocked && (
          <p role="status" className="rounded-xl border border-amber-500/40 bg-amber-500/10 px-3 py-2 text-xs text-amber-800 dark:text-amber-200">
            Trình duyệt đang chặn cookie — giao diện chỉ áp dụng tạm trong phiên này.
          </p>
        )}

        {/* Bản xem thử nhỏ bằng dữ liệu minh hoạ riêng (không lộ số tiền thật) */}
        <section aria-label="Xem thử giao diện">
          <p className="mb-2 text-xs font-medium uppercase tracking-wide text-muted">Xem thử trực tiếp</p>
          <div className="rounded-2xl border border-soft bg-[var(--bg)] p-3">
            <div className="grid grid-cols-12 gap-2.5">
              <div className="col-span-5 rounded-xl bg-[var(--balance)] p-2.5 text-white">
                <p className="text-[10px] text-white/75">Số dư mẫu</p>
                <p className="money mt-0.5 text-left text-sm font-semibold">24.500.000 ₫</p>
              </div>
              <div className="surface col-span-7 flex flex-col justify-center gap-1 rounded-xl p-2.5 text-xs">
                <div className="flex items-center justify-between gap-1">
                  <span className="text-muted">Thu</span>
                  <span className="money font-semibold text-income">+18.200.000 ₫</span>
                </div>
                <div className="flex items-center justify-between gap-1">
                  <span className="text-muted">Chi</span>
                  <span className="money font-semibold text-expense">−9.450.000 ₫</span>
                </div>
              </div>
              <div className="surface col-span-12 flex items-center justify-between gap-3 rounded-xl px-3 py-2">
                <div className="flex items-end gap-1.5" aria-hidden>
                  <span className="h-5 w-2 rounded-t bg-[var(--income)]" />
                  <span className="h-3.5 w-2 rounded-t bg-[var(--expense)]" />
                  <span className="h-6 w-2 rounded-t bg-[var(--income)]" />
                  <span className="h-4 w-2 rounded-t bg-[var(--expense)]" />
                </div>
                <div className="flex items-center gap-2" aria-hidden>
                  <svg viewBox="0 0 28 28" className="size-6">
                    <circle cx="14" cy="14" r="10" fill="none" stroke="var(--color-brand-600)" strokeWidth="4.5" strokeDasharray="38 64" />
                    <circle cx="14" cy="14" r="10" fill="none" stroke="var(--expense)" strokeWidth="4.5" strokeDasharray="20 64" strokeDashoffset="-38" />
                  </svg>
                  <span className="text-[11px] text-muted">Biểu đồ mẫu</span>
                </div>
              </div>
            </div>
          </div>
        </section>

        {/* Chế độ sáng / tối / theo thiết bị */}
        <section aria-label="Chế độ hiển thị">
          <p className="mb-2 text-xs font-medium uppercase tracking-wide text-muted">Chế độ</p>
          <div className="grid grid-cols-3 gap-1.5 rounded-xl surface-2 p-1" role="radiogroup" aria-label="Chế độ sáng tối">
            {THEME_MODES.map((m) => {
              const Icon = MODE_ICON[m.id];
              const selected = active.mode === m.id;
              return (
                <button
                  key={m.id}
                  type="button"
                  role="radio"
                  aria-checked={selected}
                  onClick={() => selectMode(m.id)}
                  className={`flex min-h-10 items-center justify-center gap-1.5 rounded-lg px-2 py-1.5 text-xs font-medium transition-colors ${
                    selected ? "surface text-[var(--text)] shadow-sm" : "text-muted hover:text-[var(--text)]"
                  }`}
                >
                  <Icon className="size-4 shrink-0" />
                  <span>{m.label}</span>
                </button>
              );
            })}
          </div>
        </section>

        {/* 5 bảng màu */}
        <section aria-label="Bảng màu">
          <p className="mb-2 text-xs font-medium uppercase tracking-wide text-muted">Bảng màu</p>
          <div className="grid grid-cols-1 gap-2" role="radiogroup" aria-label="Chọn bảng màu">
            {PALETTES.map((p, idx) => {
              const selected = active.palette === p.id && !active.customHex;
              const accent = effectiveMode === "dark" ? p.darkAccent : p.lightAccent;
              const bg = effectiveMode === "dark" ? p.darkBg : p.lightBg;
              const balance = effectiveMode === "dark" ? p.darkBalance : p.lightBalance;
              return (
                <button
                  key={p.id}
                  type="button"
                  role="radio"
                  aria-checked={selected}
                  data-testid={`palette-${p.id}`}
                  onClick={() => selectPalette(p.id)}
                  onKeyDown={(e) => handleKeyPalette(e, idx)}
                  className={`flex min-h-14 items-center gap-3 rounded-xl border p-2.5 text-left transition-colors ${
                    selected ? "border-[var(--color-brand-600)] bg-[var(--brand-50)]" : "surface hover:bg-black/[0.02] dark:hover:bg-white/[0.03]"
                  }`}
                >
                  {/* Hình thu nhỏ bảng màu */}
                  <span className="flex h-9 w-12 shrink-0 overflow-hidden rounded-lg border border-black/10" style={{ background: bg }} aria-hidden>
                    <span className="w-5" style={{ background: balance }} />
                    <span className="flex flex-1 items-center justify-center">
                      <span className="size-3.5 rounded-full" style={{ background: accent }} />
                    </span>
                  </span>
                  <span className="min-w-0 flex-1">
                    <span className="block text-sm font-medium">{p.name}</span>
                    <span className="block truncate text-xs text-muted">{p.description}</span>
                  </span>
                  {selected && (
                    <span className="grid size-6 shrink-0 place-items-center rounded-full bg-brand-600 text-[var(--brand-fg)]">
                      <IconCheck className="size-3.5" />
                    </span>
                  )}
                </button>
              );
            })}
          </div>
        </section>

        {/* Mở rộng: Màu HEX tuỳ chọn */}
        <section aria-label="Màu nhấn tuỳ chọn" className="border-t border-soft pt-4">
          <div className="mb-1.5 flex items-center justify-between">
            <label htmlFor="custom-hex-input" className="text-xs font-medium uppercase tracking-wide text-muted">
              Màu nhấn tuỳ chọn (HEX)
            </label>
            {active.customHex && (
              <button
                type="button"
                className="text-xs text-muted underline hover:text-[var(--text)]"
                onClick={() => {
                  setHexInput("");
                  setHexError(null);
                  previewTheme({ ...active, customHex: null });
                }}
              >
                Bỏ màu riêng
              </button>
            )}
          </div>
          <div className="flex items-center gap-2">
            <input
              id="custom-hex-input"
              type="text"
              value={hexInput}
              onChange={(e) => {
                setHexInput(e.target.value);
                setHexError(null);
              }}
              placeholder="#087565"
              maxLength={7}
              className="surface min-h-10 w-full rounded-xl px-3 text-sm"
            />
            <Button type="button" variant="secondary" size="sm" onClick={onApplyHex} className="min-h-10 shrink-0">
              Thử màu
            </Button>
          </div>
          {hexError && <p className="mt-1 text-xs text-expense">{hexError}</p>}
          <p className="mt-1 text-[11px] text-muted">Chỉ đổi màu nhấn và thẻ số dư; giữ nguyên màu thu, chi và cảnh báo.</p>
        </section>
      </div>
    </Drawer>
  );
}

