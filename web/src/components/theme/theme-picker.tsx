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
  if (compact)
    return (
      <button type="button" onClick={openPicker} aria-label="Giao diện" title="Chọn giao diện" data-testid="theme-trigger" className={`v4-icon ${className}`}>
        <IconPalette className="size-[19px]" />
      </button>
    );
  return (
    <Button type="button" variant="secondary" size="sm" onClick={openPicker} aria-label="Giao diện" title="Chọn giao diện & bảng màu" data-testid="theme-trigger" className={`min-h-10 gap-1.5 ${className}`}>
      <IconPalette className="size-[18px] shrink-0" />
      <span>Giao diện</span>
    </Button>
  );
}

/**
 * Ngăn chọn giao diện: xem thử trực tiếp trên trang đang mở, dùng dữ liệu minh hoạ riêng ở đầu bảng.
 * Esc / đóng / Huỷ khôi phục giao diện đã lưu; Mặc định đưa bản thử về Tím Iris + Sáng.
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
      setHexError("Nhập đúng mã màu 6 ký tự, ví dụ #6748C9");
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

  const dark = effectiveMode === "dark";
  return (
    <Drawer
      open={pickerOpen}
      onClose={cancelPreview}
      title="Giao diện"
      footer={
        <div className="flex flex-wrap items-center justify-between gap-2">
          <button type="button" className="link-accent min-h-10 text-sm" onClick={onResetDefault}>
            Mặc định
          </button>
          <div className="flex items-center gap-2">
            <button type="button" className="v4-btn" onClick={cancelPreview}>
              Hủy
            </button>
            <button type="button" className="v4-btn v4-btn-primary" onClick={() => applyTheme(active)}>
              Áp dụng
            </button>
          </div>
        </div>
      }
    >
      <div className="flex flex-col gap-[18px]">
        <p className="text-[13px] text-muted">Chọn để xem thử trực tiếp trên toàn trang.</p>
        {cookieBlocked && (
          <p role="status" className="rounded-xl border border-amber-500/40 bg-amber-500/10 px-3 py-2 text-xs text-amber-800 dark:text-amber-200">
            Trình duyệt đang chặn cookie — giao diện chỉ áp dụng tạm trong phiên này.
          </p>
        )}

        {/* Sáng / Tối / Theo thiết bị */}
        <div className="flex flex-wrap gap-2" role="radiogroup" aria-label="Chế độ sáng tối">
          {THEME_MODES.map((m) => {
            const Icon = MODE_ICON[m.id];
            const selected = active.mode === m.id;
            return (
              <button
                key={m.id}
                type="button"
                role="radio"
                aria-checked={selected}
                aria-label={m.label}
                onClick={() => selectMode(m.id)}
                className={`v4-btn ${selected ? "!border-[var(--brand-600)] !bg-[var(--soft)] text-[var(--brand-600)]" : ""}`}
              >
                <Icon className="size-[19px] shrink-0" />
                <span>{m.id === "system" ? "Thiết bị" : m.label}</span>
              </button>
            );
          })}
        </div>

        {/* 5 bảng màu: hình thu nhỏ cột thu / chi theo nền sáng hoặc thanh bên tối */}
        <div className="grid grid-cols-2 gap-3" role="radiogroup" aria-label="Chọn bảng màu">
          {PALETTES.map((p, idx) => {
            const selected = active.palette === p.id && !active.customHex;
            return (
              <button
                key={p.id}
                type="button"
                role="radio"
                aria-checked={selected}
                aria-label={p.name}
                data-testid={`palette-${p.id}`}
                onClick={() => selectPalette(p.id)}
                onKeyDown={(e) => handleKeyPalette(e, idx)}
                className={`rounded-[15px] border-2 p-2.5 text-left text-sm font-semibold transition-colors ${
                  selected ? "border-[var(--brand-600)] bg-[var(--soft)] text-[var(--brand-600)]" : "border-soft hover:bg-[var(--wash)]"
                }`}
              >
                <span className="mb-[7px] flex h-[70px] items-end gap-1 rounded-[9px] p-2.5" style={{ background: dark ? p.nav : p.lightBg }} aria-hidden>
                  {[100, 45, 25, 80, 55, 95, 70].map((h, j) => (
                    <i
                      key={j}
                      className={j === 0 ? "w-[40%] rounded-md" : "w-[8%] rounded-[3px]"}
                      style={{ height: `${h}%`, background: j === 0 ? p.lightAccent : j % 2 ? (dark ? p.darkAccent : p.bar) : "#ff9977" }}
                    />
                  ))}
                </span>
                <span className="flex items-center gap-1.5">
                  {p.name}
                  {selected && <IconCheck className="size-[15px]" />}
                </span>
              </button>
            );
          })}
        </div>

        {/* Màu HEX tuỳ chọn (tính năng sẵn có) */}
        <section aria-label="Màu nhấn tuỳ chọn" className="border-t border-soft pt-4">
          <div className="mb-1.5 flex items-center justify-between">
            <label htmlFor="custom-hex-input" className="text-xs font-semibold uppercase tracking-wide text-muted">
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
              placeholder="#6748C9"
              maxLength={7}
              className="v4-select w-full"
            />
            <button type="button" className="v4-btn shrink-0" onClick={onApplyHex}>
              Thử màu
            </button>
          </div>
          {hexError && <p className="mt-1 text-xs text-expense">{hexError}</p>}
          <p className="mt-1 text-[11px] text-muted">Chỉ đổi màu nhấn, cột thu và thẻ số dư; giữ nguyên màu thu, chi và cảnh báo.</p>
        </section>
      </div>
    </Drawer>
  );
}
