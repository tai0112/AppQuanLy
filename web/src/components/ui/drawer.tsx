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
  return (
    <div className="fixed inset-0 z-50">
      <div className={`absolute inset-0 bg-black/40 transition-opacity duration-200 ${shown ? "opacity-100" : "opacity-0"}`} onClick={onClose} aria-hidden />
      <div
        ref={panel}
        role="dialog"
        aria-modal="true"
        aria-label={title}
        className={`surface absolute bottom-0 right-0 flex max-h-[92vh] w-full flex-col rounded-t-2xl shadow-2xl transition-transform duration-200 ease-out sm:top-0 sm:h-full sm:max-h-none sm:rounded-none sm:rounded-l-2xl ${
          wide ? "sm:w-[560px]" : "sm:w-[440px]"
        } ${shown ? "translate-x-0 translate-y-0" : "translate-y-full sm:translate-x-full sm:translate-y-0"}`}
      >
        <div className="flex items-center justify-between border-b border-soft px-5 py-4">
          <h2 className="text-lg font-semibold">{title}</h2>
          <button className="rounded-lg p-1.5 hover:bg-black/5 dark:hover:bg-white/10" onClick={onClose} aria-label="Đóng">
            ✕
          </button>
        </div>
        <div className="flex-1 overflow-y-auto px-5 py-4">{children}</div>
        {footer && <div className="border-t border-soft px-5 py-3">{footer}</div>}
      </div>
    </div>
  );
}
