"use client";

import { useMemo, useState, type ReactNode } from "react";
import { Card, EmptyState, ErrorState, LoadingBlock, Skeleton, Badge } from "@/components/ui/states";
import { Button } from "@/components/ui/button";
import { periodOf } from "@/lib/period";
import { currencyInfo, formatDateTime } from "@/lib/format";
import { ALL_TIME, type TxnFilters } from "@/lib/txn-filters";
import { useLookups, useSummary, useTransactions, useTrends } from "./api";
import { ExpenseDonut, TrendChart } from "./charts";
import { Money } from "./money";
import { PeriodPicker } from "./period-picker";
import { TransactionForm } from "./transaction-form";
import { TransactionDetail } from "./transaction-detail";
import { canCreateIn, type ExpenseSlice, type FinanceScope, type Lookups, type Txn } from "./types";

export interface OverviewProps {
  scope: FinanceScope;
  /** Kỳ đang xem ("YYYY-MM") — nơi dùng giữ để quay lại vẫn đúng kỳ. */
  period: string;
  onPeriod: (m: string) => void;
  /** Mở lịch sử thu chi với bộ lọc tương ứng (thẻ, cột, lát, nguồn tiền, "Toàn bộ lịch sử"). */
  onOpen: (f: TxnFilters) => void;
  showBalances?: boolean;
  ownerLabel?: string;
}

/**
 * Tổng quan dùng chung cá nhân + quản trị: 4 thẻ (số dư hiện tại, thu, chi, chênh lệch trong kỳ), cột đôi thu / chi 6 kỳ,
 * vòng tròn cơ cấu chi (có nhóm Khác), giao dịch gần đây, nguồn tiền. Mọi số liệu từ máy chủ, cùng quy tắc tính.
 */
export function OverviewView(props: OverviewProps) {
  const lookups = useLookups(props.scope);
  if (lookups.isPending) return <LoadingBlock rows={5} />;
  if (lookups.isError) return <ErrorState error={lookups.error} onRetry={() => lookups.refetch()} />;
  return <Inner {...props} showBalances={props.showBalances ?? true} lookups={lookups.data} />;
}

function Inner({ scope, period: m, onPeriod, onOpen, showBalances, ownerLabel, lookups }: OverviewProps & { showBalances: boolean; lookups: Lookups }) {
  const [adding, setAdding] = useState(false);
  const [formSeq, setFormSeq] = useState(0);
  const [detail, setDetail] = useState<Txn | null>(null);
  const [editing, setEditing] = useState<Txn | null>(null);
  const startDay = lookups.settings.monthStartDay;
  const period = useMemo(() => periodOf(m, startDay), [m, startDay]);
  const summary = useSummary(scope, period.from, period.toExclusive);
  const trends = useTrends(scope, m, 6);
  const recent = useTransactions(scope, { allTime: true, page: 1, pageSize: 6 });
  const base = lookups.settings.baseCurrency;
  const cur = currencyInfo(base, lookups.currencies);
  const s = summary.data;
  const month: TxnFilters["period"] = { kind: "month", key: m };

  const openSlice = (x: ExpenseSlice) =>
    onOpen(x.kind === "category" ? { period: month, type: 1, categoryId: x.categoryId ?? undefined } : { period: month, type: 1, group: x.kind === "other" ? "other" : "uncategorized" });

  return (
    <div className="flex flex-col gap-5">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div className="flex flex-wrap items-center gap-2">
          <PeriodPicker value={m} startDay={startDay} onChange={onPeriod} />
          <span className="text-sm text-muted sm:hidden">{period.label}</span>
        </div>
        {canCreateIn(scope) && (
          <Button onClick={() => (setAdding(true), setFormSeq((n) => n + 1))} disabled={!lookups.accounts.length}>
            + Thêm thu / chi
          </Button>
        )}
      </div>

      {summary.isError ? (
        <ErrorState error={summary.error} onRetry={() => summary.refetch()} />
      ) : (
        <div className={`grid grid-cols-1 gap-3 min-[480px]:grid-cols-2 ${showBalances ? "lg:grid-cols-4" : "lg:grid-cols-3"}`}>
          {showBalances && (
            <StatCard tone="balance" label="Tổng số dư hiện tại" hint="Không phụ thuộc kỳ đang xem" onClick={() => document.getElementById("ov-accounts")?.scrollIntoView({ behavior: "smooth", block: "start" })}>
              {s === undefined ? <Skeleton className="mt-2 h-8 w-36 bg-white/20" /> : <Money value={s.totalBalance ?? null} code={base} currencies={lookups.currencies} className="block text-left text-2xl font-semibold" />}
            </StatCard>
          )}
          <StatCard tone="income" label="Thu trong kỳ" hint={period.label} onClick={() => onOpen({ period: month, type: 2 })}>
            {s === undefined ? <Skeleton className="mt-2 h-8 w-32" /> : <Money value={s.income} code={base} currencies={lookups.currencies} tone="income" sign className="block text-left text-2xl font-semibold" />}
          </StatCard>
          <StatCard tone="expense" label="Chi trong kỳ" hint={period.label} onClick={() => onOpen({ period: month, type: 1 })}>
            {s === undefined ? <Skeleton className="mt-2 h-8 w-32" /> : <Money value={s.expense === "0" ? "0" : `-${s.expense}`} code={base} currencies={lookups.currencies} tone="expense" className="block text-left text-2xl font-semibold" />}
          </StatCard>
          <StatCard tone="net" label="Chênh lệch thu − chi" hint={s ? `${s.transactionCount} giao dịch trong kỳ` : period.label} onClick={() => onOpen({ period: month })}>
            {s === undefined ? <Skeleton className="mt-2 h-8 w-32" /> : <Money value={s.net} code={base} currencies={lookups.currencies} tone="auto" sign className="block text-left text-2xl font-semibold" />}
          </StatCard>
        </div>
      )}
      {s?.missingRateCurrencies.length ? <p className="text-sm text-amber-600">Chưa có tỷ giá cho {s.missingRateCurrencies.join(", ")} — các khoản này được cộng theo số gốc giống ứng dụng.</p> : null}

      <div className="grid grid-cols-1 gap-4 lg:grid-cols-5">
        <Card className="lg:col-span-3">
          <ChartHeader title="Thu chi 6 kỳ gần nhất" hint="Bấm cột để xem giao dịch thu / chi của kỳ" />
          {trends.isPending ? <LoadingBlock rows={4} /> : trends.isError ? <ErrorState error={trends.error} onRetry={() => trends.refetch()} /> : <TrendChart points={trends.data.points} cur={cur} activeKey={m} onSelect={(key, type) => onOpen({ period: { kind: "month", key }, type })} />}
        </Card>
        <Card className="lg:col-span-2">
          <ChartHeader title="Cơ cấu chi trong kỳ" hint="Bấm lát hoặc dòng để xem giao dịch của nhóm" />
          {!s ? (
            <LoadingBlock rows={4} />
          ) : s.topExpenseCategories.length === 0 || s.expense === "0" ? (
            <EmptyState title="Chưa có khoản chi trong kỳ">Biểu đồ sẽ hiện khi có khoản chi.</EmptyState>
          ) : (
            <ExpenseDonut slices={s.topExpenseCategories} total={s.expense} cur={cur} onSelect={openSlice} />
          )}
        </Card>
      </div>

      <div className={`grid grid-cols-1 gap-4 ${showBalances ? "lg:grid-cols-2" : ""}`}>
        <Card>
          <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
            <h2 className="font-semibold">Giao dịch gần đây</h2>
            <Button variant="secondary" size="sm" onClick={() => onOpen(ALL_TIME)}>
              Toàn bộ lịch sử →
            </Button>
          </div>
          {recent.isPending ? (
            <LoadingBlock rows={4} />
          ) : recent.isError ? (
            <ErrorState error={recent.error} onRetry={() => recent.refetch()} />
          ) : recent.data.items.length === 0 ? (
            <EmptyState title="Chưa có giao dịch nào" />
          ) : (
            <ul className="divide-y divide-[var(--border)]">
              {recent.data.items.map((t) => (
                <li key={t.id}>
                  <button type="button" onClick={() => setDetail(t)} className="flex min-h-12 w-full items-center justify-between gap-3 py-2 text-left text-sm hover:bg-black/[0.02] dark:hover:bg-white/[0.03]">
                    <span className="min-w-0">
                      <span className="block truncate">{t.type === 3 ? "Chuyển khoản" : (t.categoryName ?? "Chưa phân loại")}</span>
                      <span className="block text-xs text-muted">
                        {formatDateTime(t.occurredAt)} · {t.accountName}
                      </span>
                    </span>
                    <Money value={(t.type === 1 ? "-" : t.type === 2 ? "+" : "") + t.amount} code={t.currencyCode} currencies={lookups.currencies} tone={t.type === 1 ? "expense" : t.type === 2 ? "income" : undefined} className="font-medium" />
                  </button>
                </li>
              ))}
            </ul>
          )}
        </Card>
        {showBalances && (
          <Card>
            <h2 id="ov-accounts" className="mb-3 scroll-mt-20 font-semibold">
              Nguồn tiền
            </h2>
            {!s ? (
              <LoadingBlock rows={3} />
            ) : !s.accounts?.length ? (
              <EmptyState title="Chưa có nguồn tiền" />
            ) : (
              <ul className="divide-y divide-[var(--border)]">
                {s.accounts.map((a) => (
                  <li key={a.id}>
                    <button type="button" onClick={() => onOpen({ period: { kind: "all" }, accountId: a.id })} className="flex min-h-12 w-full items-center justify-between gap-3 py-2 text-left text-sm hover:bg-black/[0.02] dark:hover:bg-white/[0.03]">
                      <span className="flex min-w-0 items-center gap-2">
                        <span className="size-2.5 shrink-0 rounded-full" style={{ background: a.color ?? "var(--muted)" }} aria-hidden />
                        <span className="truncate">{a.name}</span>
                        {a.isArchived && <Badge>Lưu trữ</Badge>}
                        {!a.includeInTotal && <Badge tone="amber">Ngoài tổng</Badge>}
                      </span>
                      <Money value={a.balance} code={a.currencyCode} currencies={lookups.currencies} className="font-medium" />
                    </button>
                  </li>
                ))}
              </ul>
            )}
          </Card>
        )}
      </div>
      {s && <p className="text-xs text-muted">Số liệu trên máy chủ lúc {formatDateTime(s.computedAt)}. Dữ liệu chưa đồng bộ từ điện thoại sẽ chưa có ở đây.</p>}

      <TransactionDetail scope={scope} lookups={lookups} txn={detail} ownerLabel={ownerLabel} onClose={() => setDetail(null)} onEdit={(t) => (setDetail(null), setEditing(t), setFormSeq((n) => n + 1))} />
      <TransactionForm key={formSeq} scope={scope} lookups={lookups} open={adding || !!editing} initial={editing} ownerLabel={ownerLabel} onClose={() => (setAdding(false), setEditing(null))} />
    </div>
  );
}

function ChartHeader({ title, hint }: { title: string; hint: string }) {
  return (
    <div className="mb-3">
      <h2 className="font-semibold">{title}</h2>
      <p className="text-xs text-muted">{hint}</p>
    </div>
  );
}

const TONES = {
  balance: "bg-[var(--balance)] text-white border-transparent [&_.text-muted]:text-white/75",
  income: "surface border-t-4 border-t-[var(--income)]",
  expense: "surface border-t-4 border-t-[var(--expense)]",
  net: "surface border-t-4 border-t-[var(--border)]",
};

function StatCard({ tone, label, hint, onClick, children }: { tone: keyof typeof TONES; label: string; hint?: string; onClick?: () => void; children: ReactNode }) {
  return (
    <button
      type="button"
      onClick={onClick}
      className={`anim-in min-h-28 min-w-0 rounded-2xl border p-4 text-left shadow-sm transition-transform hover:-translate-y-0.5 focus-visible:-translate-y-0.5 ${TONES[tone]}`}
    >
      <p className={`text-sm ${tone === "balance" ? "text-white/85" : "text-muted"}`}>{label}</p>
      <div className="mt-1 min-w-0 break-words [&_.money]:whitespace-normal [&_.money]:[overflow-wrap:anywhere]">{children}</div>
      {hint && <p className={`mt-1 text-xs ${tone === "balance" ? "text-white/70" : "text-muted"}`}>{hint}</p>}
    </button>
  );
}
