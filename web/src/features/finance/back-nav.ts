"use client";

import { useEffect, useSyncExternalStore } from "react";

/**
 * Quay lại từ danh sách mở bằng biểu đồ / thẻ / nhãn: nhớ trang nguồn (đường dẫn + query: chủ dữ liệu, kỳ, tab) và vị trí cuộn
 * trong sessionStorage của tab hiện tại. Không lưu số tiền hay dữ liệu giao dịch.
 */
const BACK = "lt_back_v4";
const RESTORE = "lt_back_restore_v4";

export interface BackEntry {
  href: string;
  y: number;
  label: string;
}

const here = () => window.location.pathname + window.location.search;

export function rememberBack(label: string) {
  try {
    sessionStorage.setItem(BACK, JSON.stringify({ href: here(), y: Math.round(window.scrollY), label } satisfies BackEntry));
  } catch {
    /* chế độ riêng tư: nút Quay lại dùng lịch sử trình duyệt */
  }
}

export function readBack(): BackEntry | null {
  if (typeof window === "undefined") return null;
  try {
    const v = JSON.parse(sessionStorage.getItem(BACK) ?? "null") as BackEntry | null;
    return v && typeof v.href === "string" && v.href.startsWith("/") && !v.href.startsWith("//") ? v : null;
  } catch {
    return null;
  }
}

/** Đánh dấu cần khôi phục cuộn cho trang nguồn rồi trả về đường dẫn để điều hướng. */
export function takeBack(): BackEntry | null {
  const b = readBack();
  if (!b) return null;
  try {
    sessionStorage.removeItem(BACK);
    sessionStorage.setItem(RESTORE, JSON.stringify(b));
  } catch {
    /* bỏ qua */
  }
  return b;
}

/** Trang nguồn: khi dữ liệu đã sẵn sàng, cuộn về vị trí cũ (thử lại tới khi trang đủ cao, tối đa ~3 giây). */
export function useRestoreScroll(ready: boolean) {
  useEffect(() => {
    if (!ready) return;
    let entry: BackEntry | null = null;
    try {
      entry = JSON.parse(sessionStorage.getItem(RESTORE) ?? "null");
    } catch {
      entry = null;
    }
    if (!entry || entry.href !== here()) return;
    sessionStorage.removeItem(RESTORE);
    const y = entry.y;
    let tries = 0;
    const id = window.setInterval(() => {
      tries++;
      if (document.documentElement.scrollHeight >= y + window.innerHeight || tries > 30) {
        window.scrollTo({ top: y, behavior: "instant" as ScrollBehavior });
        window.clearInterval(id);
      }
    }, 100);
    return () => window.clearInterval(id);
  }, [ready]);
}

const noop = () => () => {};
/** Mục quay lại (đọc sau khi hydrate; máy chủ luôn null để không lệch giao diện). */
export function useBackEntry(): BackEntry | null {
  const raw = useSyncExternalStore(
    noop,
    () => {
      try {
        return sessionStorage.getItem(BACK);
      } catch {
        return null;
      }
    },
    () => null,
  );
  if (!raw) return null;
  try {
    const v = JSON.parse(raw) as BackEntry;
    return typeof v?.href === "string" && v.href.startsWith("/") && !v.href.startsWith("//") ? v : null;
  } catch {
    return null;
  }
}
