"use client";

import { useEffect, useRef, useState, type ReactNode } from "react";

/**
 * Ngăn trượt bên phải (desktop) / từ dưới (di động). Bàn phím: Esc đóng, Tab giữ trong ngăn, trả focus khi đóng.
 * Mở / đóng có chuyển động (giữ DOM tới khi hết hiệu ứng).
 */
export function Drawer({ open, onClose, title, children, footer, wide }: { open: boolean; onClose: () => void; title: string; children: ReactNode; footer?: ReactNode; wide?: boolean }) {
  // "đang đóng" chỉ kéo dài tới hết hiệu ứng; DOM tồn tại khi mở HOẶC đang đóng.
  // Hẹn giờ cũ chỉ tắt "đang đóng" nên không bao giờ gỡ được một ngăn đang mở.
  const [closing, setClosing] = useState(false);
  const [shown, setShown] = useState(false);
  const [prevOpen, setPrevOpen] = useState(open);
  const panel = useRef<HTMLDivElement>(null);
  const restore = useRef<HTMLElement | null>(null);
  // Trạng thái suy ra khi prop đổi (điều chỉnh trong lúc render, không qua effect)
  if (open !== prevOpen) {
    setPrevOpen(open);
    setClosing(!open);
    if (!open) setShown(false);
  }

  useEffect(() => {
    if (open) {
      restore.current = document.activeElement as HTMLElement | null;
      const id = requestAnimationFrame(() => requestAnimationFrame(() => setShown(true)));
      return () => cancelAnimationFrame(id);
    }
    if (!closing) return;
    const t = setTimeout(() => {
      setClosing(false);
      restore.current?.focus?.();
    }, 220);
    return () => clearTimeout(t);
  }, [open, closing]);

  useEffect(() => {
    if (!shown) return;
    const el = panel.current;
    el?.querySelector<HTMLElement>("[data-autofocus], input, select, textarea, button")?.focus();
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") onClose();
      if (e.key === "Tab" && el) {
        const items = [...el.querySelectorAll<HTMLElement>("a[href], button:not([disabled]), input, select, textarea, [tabindex]:not([tabindex='-1'])")];
        if (!items.length) return;
        const first = items[0]!;
        const last = items[items.length - 1]!;
        if (e.shiftKey && document.activeElement === first) {
          e.preventDefault();
          last.focus();
        } else if (!e.shiftKey && document.activeElement === last) {
          e.preventDefault();
          first.focus();
        }
      }
    };
    document.addEventListener("keydown", onKey);
    return () => document.removeEventListener("keydown", onKey);
  }, [shown, onClose]);

  if (!open && !closing) return null;
  // V4: hộp thoại giữa màn hình (bo 22 px) trên máy tính, tấm trượt từ dưới trên điện thoại
  return (
    <div className="fixed inset-0 z-50 flex items-end justify-center sm:items-center sm:p-4">
      <div className={`absolute inset-0 bg-[var(--scrim)] transition-opacity duration-200 ${shown ? "opacity-100" : "opacity-0"}`} onClick={onClose} aria-hidden />
      <div
        ref={panel}
        role="dialog"
        aria-modal="true"
        aria-label={title}
        className={`relative flex max-h-[92dvh] w-full flex-col rounded-t-[22px] border border-soft bg-[var(--surface)] text-[var(--text)] shadow-[0_20px_80px_#10102839] transition-[transform,opacity] duration-200 ease-out sm:max-h-[90dvh] sm:rounded-[22px] ${
          wide ? "sm:max-w-[600px]" : "sm:max-w-[500px]"
        } ${shown ? "translate-y-0 opacity-100 sm:scale-100" : "translate-y-full opacity-100 sm:translate-y-2 sm:scale-[0.98] sm:opacity-0"}`}
      >
        <div className="flex items-center justify-between gap-3 px-[22px] pt-[18px] pb-3">
          <h2 className="text-lg font-semibold tracking-tight">{title}</h2>
          <button type="button" className="v4-icon" onClick={onClose} aria-label="Đóng">
            <svg width="19" height="19" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.85" strokeLinecap="round" aria-hidden>
              <path d="M5 5l14 14M19 5 5 19" />
            </svg>
          </button>
        </div>
        <div className="flex-1 overflow-y-auto px-[22px] pt-1 pb-6">{children}</div>
        {footer && <div className="border-t border-soft px-[22px] py-3">{footer}</div>}
      </div>
    </div>
  );
}
