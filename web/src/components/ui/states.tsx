"use client";

import type { ReactNode } from "react";
import { BffError } from "@/lib/bff";
import { Button } from "./button";

export function Skeleton({ className = "h-5 w-full" }: { className?: string }) {
  return <div className={`skeleton ${className}`} aria-hidden />;
}

export function LoadingBlock({ rows = 4 }: { rows?: number }) {
  return (
    <div className="flex flex-col gap-3" role="status" aria-label="Đang tải">
      {Array.from({ length: rows }, (_, i) => (
        <Skeleton key={i} className="h-10 w-full" />
      ))}
    </div>
  );
}

export function EmptyState({ title, children }: { title: string; children?: ReactNode }) {
  return (
    <div className="anim-fade flex flex-col items-center gap-2 rounded-2xl border border-dashed border-soft px-6 py-10 text-center">
      <p className="font-medium">{title}</p>
      {children && <div className="text-sm text-muted">{children}</div>}
    </div>
  );
}

/** Lỗi có phân loại: mất mạng, thiếu quyền, phiên truy cập, hết thời gian, giới hạn tần suất. */
export function ErrorState({ error, onRetry }: { error: unknown; onRetry?: () => void }) {
  const e = error instanceof BffError ? error : null;
  const title =
    e?.code === "OFFLINE"
      ? "Mất kết nối mạng"
      : e?.status === 403
        ? "Bạn không có quyền xem nội dung này"
        : e?.status === 404
          ? "Không tìm thấy dữ liệu"
          : e?.status === 429
            ? "Thao tác quá nhanh"
            : e?.status === 504
              ? "Máy chủ phản hồi chậm"
              : "Không tải được dữ liệu";
  return (
    <div role="alert" className="anim-fade flex flex-col items-center gap-3 rounded-2xl border border-soft px-6 py-8 text-center">
      <p className="font-medium">{title}</p>
      {e?.message && <p className="text-sm text-muted">{e.message}</p>}
      {e?.retryAfter && <p className="text-sm text-muted">Thử lại sau {e.retryAfter} giây.</p>}
      {onRetry && e?.status !== 403 && (
        <Button variant="secondary" size="sm" onClick={onRetry}>
          Thử lại
        </Button>
      )}
    </div>
  );
}

export function Badge({ children, tone = "neutral" }: { children: ReactNode; tone?: "neutral" | "green" | "red" | "amber" | "blue" }) {
  const t = {
    neutral: "bg-black/5 dark:bg-white/10",
    green: "bg-income/15 text-income",
    red: "bg-expense/15 text-expense",
    amber: "bg-amber-500/15 text-amber-700 dark:text-amber-300",
    blue: "bg-brand-500/15 text-brand-600 dark:text-brand-100",
  }[tone];
  return <span className={`inline-flex items-center rounded-full px-2 py-0.5 text-xs font-medium ${t}`}>{children}</span>;
}

export function Card({ children, className = "" }: { children: ReactNode; className?: string }) {
  return <section className={`surface card-shadow anim-in rounded-[21px] p-4 sm:p-5 ${className}`}>{children}</section>;
}

export function Pagination({ page, pageSize, total, onPage }: { page: number; pageSize: number; total: number; onPage: (p: number) => void }) {
  const pages = Math.max(1, Math.ceil(total / pageSize));
  return (
    <nav className="flex items-center justify-between gap-3 pt-3 text-sm" aria-label="Phân trang">
      <span className="text-muted">
        {total === 0 ? "0 dòng" : `${(page - 1) * pageSize + 1}–${Math.min(page * pageSize, total)} / ${total}`}
      </span>
      <div className="flex gap-2">
        <Button variant="secondary" size="sm" disabled={page <= 1} onClick={() => onPage(page - 1)}>
          ← Trước
        </Button>
        <Button variant="secondary" size="sm" disabled={page >= pages} onClick={() => onPage(page + 1)}>
          Sau →
        </Button>
      </div>
    </nav>
  );
}
