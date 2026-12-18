"use client";

import { useMemo, useState } from "react";
import { Card, EmptyState, ErrorState, LoadingBlock, Skeleton } from "@/components/ui/states";
import { Button } from "@/components/ui/button";
import { currentPeriodKey, periodOf } from "@/lib/period";
import { formatDateTime, formatMoney, currencyInfo } from "@/lib/format";
import { useLookups, useSummary, useTransactions } from "./api";
import { Money } from "./money";
import { PeriodPicker } from "./period-picker";
import { TransactionForm } from "./transaction-form";
import type { FinanceScope, Lookups } from "./types";

/** Tổng quan kỳ: số dư, thu, chi, chênh lệch (bấm số mở danh sách cùng bộ lọc), top danh mục chi, giao dịch gần nhất. */
export function OverviewView({ scope, onOpenList, showBalances = true }: { scope: FinanceScope; onOpenList: (m: string, type?: number) => void; showBalances?: boolean }) {
  const lookups = useLookups(scope);
  if (lookups.isPending) return <LoadingBlock rows={5} />;
  if (lookups.isError) return <ErrorState error={lookups.error} onRetry={() => lookups.refetch()} />;
  return <Inner scope={scope} lookups={lookups.data} onOpenList={onOpenList} showBalances={showBalances} />;
}

function Inner({ scope, lookups, onOpenList, showBalances }: { scope: FinanceScope; lookups: Lookups; onOpenList: (m: string, type?: number) => void; showBalances: boolean }) {
  const [m, setM] = useState(() => currentPeriodKey(lookups.settings.monthStartDay));
  const [adding, setAdding] = useState(false);
  const [formSeq, setFormSeq] = useState(0);
  const period = useMemo(() => periodOf(m, lookups.settings.monthStartDay), [m, lookups.settings.monthStartDay]);
  const summary = useSummary(scope, period.from, period.toExclusive);
  const recent = useTransactions(scope, { from: period.from, to: period.toExclusive, page: 1, pageSize: 6 });
  const base = lookups.settings.baseCurrency;
  const s = summary.data;
  const maxCat = Math.max(1, ...(s?.topExpenseCategories.map((c) => Number(c.amount)) ?? [1]));

  const open = (type?: number | "all") => (type === undefined ? undefined : () => onOpenList(m, type === "all" ? undefined : type));

  return (
    <div className="flex flex-col gap-5">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <PeriodPicker value={m} startDay={lookups.settings.monthStartDay} onChange={setM} />
        {scope.kind === "me" && (
          <Button onClick={() => (setAdding(true), setFormSeq((n) => n + 1))} disabled={!lookups.accounts.length}>
            + Thêm giao dịch
          </Button>
        )}
      </div>
      {summary.isError ? (
        <ErrorState error={summary.error} onRetry={() => summary.refetch()} />
      ) : (
        <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">
          {showBalances && <Stat label="Tổng số dư hiện tại" value={s ? (s.totalBalance ?? null) : undefined} lookups={lookups} />}
          <Stat label="Thu trong kỳ" value={s?.income} tone="income" onClick={open(2)} lookups={lookups} />
          <Stat label="Chi trong kỳ" value={s?.expense} tone="expense" onClick={open(1)} lookups={lookups} />
          <Stat label="Chênh lệch" value={s?.net} tone="auto" onClick={open("all")} lookups={lookups} />
        </div>
      )}
      {s?.missingRateCurrencies.length ? (
        <p className="text-sm text-amber-600">Chưa có tỷ giá cho {s.missingRateCurrencies.join(", ")} — các khoản này được cộng theo số gốc giống ứng dụng.</p>
      ) : null}
      <div className="grid gap-4 lg:grid-cols-2">
        <Card>
          <h2 className="mb-3 font-semibold">Chi nhiều nhất</h2>
          {!s ? (
            <LoadingBlock rows={4} />
          ) : s.topExpenseCategories.length === 0 ? (
            <EmptyState title="Chưa có khoản chi trong kỳ" />
          ) : (
            <ul className="flex flex-col gap-3">
              {s.topExpenseCategories.map((c) => (
                <li key={c.categoryId ?? "none"}>
                  <div className="flex justify-between gap-3 text-sm">
                    <span>{c.name}</span>
                    <span className="money">{formatMoney(c.amount, currencyInfo(base, lookups.currencies))}</span>
                  </div>
                  <div className="mt-1 h-2 rounded-full surface-2">
                    <div className="h-2 rounded-full bg-expense/80 transition-[width] duration-500" style={{ width: `${(Number(c.amount) / maxCat) * 100}%`, background: c.color ?? undefined }} />
                  </div>
                </li>
              ))}
            </ul>
          )}
        </Card>
        <Card>
          <div className="mb-3 flex items-center justify-between">
            <h2 className="font-semibold">Giao dịch gần đây</h2>
            <Button variant="ghost" size="sm" onClick={() => onOpenList(m)}>
              Xem tất cả →
            </Button>
          </div>
          {recent.isPending ? (
            <LoadingBlock rows={4} />
          ) : recent.isError ? (
            <ErrorState error={recent.error} onRetry={() => recent.refetch()} />
          ) : recent.data.items.length === 0 ? (
            <EmptyState title="Chưa có giao dịch trong kỳ" />
          ) : (
            <ul className="divide-y divide-[var(--border)]">
              {recent.data.items.map((t) => (
                <li key={t.id} className="flex justify-between gap-3 py-2 text-sm">
                  <div className="min-w-0">
                    <p className="truncate">{t.type === 3 ? "Chuyển khoản" : t.categoryName}</p>
                    <p className="text-xs text-muted">{formatDateTime(t.occurredAt)}</p>
                  </div>
                  <Money value={(t.type === 1 ? "-" : t.type === 2 ? "+" : "") + t.amount} code={t.currencyCode} currencies={lookups.currencies} tone={t.type === 1 ? "expense" : t.type === 2 ? "income" : undefined} />
                </li>
              ))}
            </ul>
          )}
        </Card>
      </div>
      {s && <p className="text-xs text-muted">Số liệu trên máy chủ lúc {formatDateTime(s.computedAt)}. Dữ liệu chưa đồng bộ từ điện thoại sẽ chưa có ở đây.</p>}
      {scope.kind === "me" && <TransactionForm key={formSeq} scope={scope} lookups={lookups} open={adding} initial={null} onClose={() => setAdding(false)} />}
    </div>
  );
}

function Stat({ label, value, tone, onClick, lookups }: { label: string; value?: string | null; tone?: "income" | "expense" | "auto"; onClick?: () => void; lookups: Lookups }) {
  return (
    <button
      className="surface anim-in rounded-2xl p-4 text-left transition-transform hover:-translate-y-0.5 focus-visible:-translate-y-0.5 disabled:cursor-default disabled:hover:translate-y-0"
      onClick={onClick}
      disabled={!onClick}
    >
      <p className="text-sm text-muted">{label}</p>
      {value === undefined ? (
        <Skeleton className="mt-2 h-7 w-32" />
      ) : (
        <Money value={value} code={lookups.settings.baseCurrency} currencies={lookups.currencies} tone={tone} className="mt-1 block text-left text-2xl font-semibold" />
      )}
    </button>
  );
}
