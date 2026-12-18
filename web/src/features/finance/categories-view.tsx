"use client";

import { useMemo } from "react";
import { Card, EmptyState, ErrorState, LoadingBlock, Skeleton } from "@/components/ui/states";
import { periodOf } from "@/lib/period";
import type { TxnFilters } from "@/lib/txn-filters";
import { useLookups, useSummary } from "./api";
import { Money } from "./money";
import { PeriodPicker } from "./period-picker";
import type { FinanceScope, Lookups } from "./types";

/** Cây danh mục thu / chi kèm số tiền + số giao dịch trong kỳ (danh mục gốc gồm cả danh mục con). Bấm để xem giao dịch liên quan. */
export function CategoriesView({ scope, period, onPeriod, onOpen }: { scope: FinanceScope; period: string; onPeriod: (m: string) => void; onOpen: (f: TxnFilters) => void }) {
  const lookups = useLookups(scope);
  if (lookups.isPending) return <LoadingBlock rows={6} />;
  if (lookups.isError) return <ErrorState error={lookups.error} onRetry={() => lookups.refetch()} />;
  return <Inner scope={scope} period={period} onPeriod={onPeriod} onOpen={onOpen} lookups={lookups.data} />;
}

function Inner({ scope, period: m, onPeriod, onOpen, lookups }: { scope: FinanceScope; period: string; onPeriod: (m: string) => void; onOpen: (f: TxnFilters) => void; lookups: Lookups }) {
  const p = useMemo(() => periodOf(m, lookups.settings.monthStartDay), [m, lookups.settings.monthStartDay]);
  const summary = useSummary(scope, p.from, p.toExclusive);
  const stats = new Map((summary.data?.categoryStats ?? []).map((x) => [x.categoryId, x]));
  const cats = lookups.categories;
  const base = lookups.settings.baseCurrency;

  const group = (type: 1 | 2, title: string) => {
    const roots = cats.filter((c) => c.type === type && !c.parentId);
    const total = type === 1 ? summary.data?.expense : summary.data?.income;
    return (
      <Card>
        <div className="mb-3 flex items-baseline justify-between gap-2">
          <h2 className="font-semibold">{title}</h2>
          {total !== undefined && <Money value={total} code={base} currencies={lookups.currencies} tone={type === 1 ? "expense" : "income"} className="text-sm font-medium" />}
        </div>
        {roots.length === 0 ? (
          <EmptyState title="Chưa có danh mục" />
        ) : (
          <ul className="flex flex-col gap-1">
            {roots.map((r) => {
              const kids = cats.filter((c) => c.parentId === r.id);
              const st = stats.get(r.id);
              return (
                <li key={r.id}>
                  <button
                    type="button"
                    onClick={() => onOpen({ period: { kind: "month", key: m }, type, categoryId: r.id })}
                    className="flex min-h-11 w-full items-center justify-between gap-3 rounded-xl px-2 text-left hover:bg-black/[0.03] dark:hover:bg-white/[0.04]"
                    aria-label={`Xem giao dịch danh mục ${r.name} trong ${p.label}`}
                  >
                    <span className="flex min-w-0 items-center gap-2">
                      <span className="size-3 shrink-0 rounded-full" style={{ background: r.color ?? "var(--muted)" }} aria-hidden />
                      <span className="truncate font-medium">{r.name}</span>
                    </span>
                    <span className="shrink-0 text-right text-sm">
                      {!summary.data ? (
                        <Skeleton className="h-4 w-20" />
                      ) : st ? (
                        <>
                          <Money value={st.amount} code={base} currencies={lookups.currencies} className="font-medium" />
                          <span className="block text-xs text-muted">{st.count} giao dịch</span>
                        </>
                      ) : (
                        <span className="text-xs text-muted">Chưa phát sinh</span>
                      )}
                    </span>
                  </button>
                  {kids.length > 0 && (
                    <ul className="ml-7 mt-1 flex flex-wrap gap-1.5 pb-1">
                      {kids.map((k) => (
                        <li key={k.id}>
                          <button type="button" onClick={() => onOpen({ period: { kind: "month", key: m }, type, categoryId: k.id })} className="min-h-8 rounded-full surface-2 px-2.5 text-sm hover:brightness-95">
                            {k.name}
                          </button>
                        </li>
                      ))}
                    </ul>
                  )}
                </li>
              );
            })}
          </ul>
        )}
      </Card>
    );
  };
  return (
    <div className="flex flex-col gap-4">
      <div className="flex flex-wrap items-center gap-2">
        <PeriodPicker value={m} startDay={lookups.settings.monthStartDay} onChange={onPeriod} />
      </div>
      {summary.isError && <ErrorState error={summary.error} onRetry={() => summary.refetch()} />}
      <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
        {group(1, "Danh mục chi")}
        {group(2, "Danh mục thu")}
      </div>
      <p className="text-xs text-muted">Số tiền của danh mục gốc gồm cả danh mục con, quy đổi về {base}. Thêm / sửa danh mục trên ứng dụng.</p>
    </div>
  );
}
