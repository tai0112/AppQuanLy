"use client";

import { useMemo, useState, type ReactNode } from "react";
import { ErrorState, LoadingBlock } from "@/components/ui/states";
import { useMask } from "@/components/shell/shell";
import { periodOf } from "@/lib/period";
import { currencyInfo, formatMoney } from "@/lib/format";
import type { TxnFilters } from "@/lib/txn-filters";
import { useBreakdown, useLookups, useSummary, useTrends } from "./api";
import { HBarList, type HBar } from "./charts";
import { FinanceHeader, PeriodSelect } from "./finance-header";
import { CashFlowPanel, DonutPanel } from "./overview-view";
import { TransactionForm } from "./transaction-form";
import { useRestoreScroll } from "./back-nav";
import { MASK, money, Panel, pctText, SERIES } from "./visual";
import { canCreateIn, type Breakdown, type ExpenseSlice, type FinanceScope, type Lookups, type TrendPoint } from "./types";

/** Một dòng mức sử dụng ngân sách (đợt C cấp dữ liệu từ API hạn mức). */
export interface BudgetUsage {
  key: string;
  name: string;
  spent: string;
  limit: string | null;
  color?: string | null;
  filter: TxnFilters;
}

export interface AnalysisProps {
  scope: FinanceScope;
  period: string;
  onPeriod: (m: string) => void;
  onOpen: (f: TxnFilters) => void;
  ownerLabel?: string;
  title?: string;
  subtitle?: ReactNode;
  onOpenCategories?: () => void;
  onSearch?: () => void;
  /** Ngân sách của kỳ: chỉ vẽ thẻ khi có dữ liệu (API hạn mức thuộc đợt C). */
  budgets?: BudgetUsage[];
}

/**
 * Ngày "YYYY-MM-DD" → nhãn "Ngày 1 – 7" (kỳ nằm trọn một tháng) hoặc "29/12 – 4/1".
 * Kỳ bắt đầu giữa tháng (vd. ngày 15) đi qua hai tháng → luôn ghi tháng để "12 – 14" không bị hiểu nhầm tháng.
 */
export function weekLabel(first: string, last: string, withMonth = false) {
  const [, m1, d1] = first.split("-").map(Number) as [number, number, number];
  const [, m2, d2] = last.split("-").map(Number) as [number, number, number];
  return m1 === m2 && !withMonth ? `Ngày ${d1} – ${d2}` : `${d1}/${m1} – ${d2}/${m2}`;
}

const crossMonth = (w: readonly { firstDay: string; lastDay: string }[]) => !!w.length && w[0]!.firstDay.slice(0, 7) !== w[w.length - 1]!.lastDay.slice(0, 7);

/** (Thu − Chi) / Thu × 100; thu bằng 0 → null ("Chưa có thu"). */
export function remainingRatio(p: Pick<TrendPoint, "income" | "expense">): number | null {
  const inc = Number(p.income);
  if (!(inc > 0)) return null;
  return ((inc - Number(p.expense)) / inc) * 100;
}

/**
 * Phân tích V4: sáu biểu đồ theo mẫu — Dòng tiền, Cơ cấu chi, Chi theo tuần, Chi theo nguồn tiền, Tỷ lệ tiền còn lại, Mức sử dụng ngân sách
 * (khi có dữ liệu). Mọi số liệu tổng hợp trên máy chủ cho TOÀN BỘ kỳ (summary, trends, breakdown), không vẽ từ một trang danh sách.
 */
export function AnalysisView(props: AnalysisProps) {
  const lookups = useLookups(props.scope);
  if (lookups.isPending) return <LoadingBlock rows={6} />;
  if (lookups.isError) return <ErrorState error={lookups.error} onRetry={() => lookups.refetch()} />;
  return <Inner {...props} lookups={lookups.data} />;
}

function Inner({ scope, period: m, onPeriod, onOpen, ownerLabel, title, subtitle, onOpenCategories, onSearch, budgets, lookups }: AnalysisProps & { lookups: Lookups }) {
  const [hidden] = useMask();
  const [adding, setAdding] = useState(false);
  const [formSeq, setFormSeq] = useState(0);
  const startDay = lookups.settings.monthStartDay;
  const period = useMemo(() => periodOf(m, startDay), [m, startDay]);
  const summary = useSummary(scope, period.from, period.toExclusive);
  const breakdown = useBreakdown(scope, period.from, period.toExclusive);
  const trends = useTrends(scope, m, 6);
  const cur = currencyInfo(lookups.settings.baseCurrency, lookups.currencies);
  const month: TxnFilters["period"] = { kind: "month", key: m };
  useRestoreScroll(!!summary.data && !!breakdown.data && !!trends.data);
  const s = summary.data;
  const missing = [...new Set([...(s?.missingRateCurrencies ?? []), ...(breakdown.data?.missingRateCurrencies ?? []), ...(trends.data?.missingRateCurrencies ?? [])])];

  const openSlice = (x: ExpenseSlice) =>
    onOpen(x.kind === "category" ? { period: month, type: 1, categoryId: x.categoryId ?? undefined } : { period: month, type: 1, group: x.kind === "other" ? "other" : "uncategorized" });

  return (
    <div>
      <FinanceHeader
        title={title}
        subtitle={subtitle}
        period={<PeriodSelect value={m} startDay={startDay} onChange={onPeriod} />}
        onSearch={onSearch}
        onAdd={canCreateIn(scope) ? () => (setAdding(true), setFormSeq((n) => n + 1)) : undefined}
        addDisabled={!lookups.accounts.length}
      />
      {missing.length ? (
        <p className="mb-[19px] rounded-xl border border-amber-500/30 bg-amber-500/10 px-3 py-2 text-sm text-amber-800 dark:text-amber-200" role="status" data-testid="missing-fx">
          Chưa có tỷ giá cho {missing.join(", ")} — các khoản này được cộng theo số gốc giống ứng dụng.
        </p>
      ) : null}
      <div className="v4-grid">
        <CashFlowPanel scope={scope} m={m} cur={cur} hidden={hidden} trends={trends} onOpen={onOpen} />
        {summary.isError ? (
          <ErrorState error={summary.error} onRetry={() => summary.refetch()} />
        ) : (
          <DonutPanel s={s} cur={cur} hidden={hidden} label={period.label} onSlice={openSlice} onTotal={() => onOpen({ period: month, type: 1 })} onDetail={onOpenCategories} />
        )}
        <BreakdownPanels q={breakdown} label={period.label} hidden={hidden} cur={cur} month={month} onOpen={onOpen} />
        <Panel title="Tỷ lệ tiền còn lại" sub="(Thu − Chi) / Thu">
          {trends.isPending ? (
            <LoadingBlock rows={4} />
          ) : trends.isError ? (
            <ErrorState error={trends.error} onRetry={() => trends.refetch()} />
          ) : (
            <HBarList
              hidden={hidden}
              items={[...trends.data.points].reverse().map((p): HBar => {
                const r = remainingRatio(p);
                const name = `Tháng ${Number(p.key.slice(5))}${p.key.slice(0, 4) !== m.slice(0, 4) ? `/${p.key.slice(0, 4)}` : ""}`;
                const text = r === null ? "Chưa có thu" : pctText(r, hidden);
                return {
                  key: p.key,
                  label: name,
                  value: r === null ? 0 : Math.abs(r),
                  valueText: text,
                  color: r !== null && r < 0 ? "var(--expense)" : "var(--bar)",
                  danger: r !== null && r < 0,
                  ariaLabel: `Tỷ lệ còn lại ${name}: ${hidden ? "đang ẩn" : text} — mở mọi khoản thu và chi`,
                  onSelect: () => onOpen({ period: { kind: "month", key: p.key }, noTransfers: true }),
                  testId: `ratio-${p.key}`,
                };
              })}
            />
          )}
        </Panel>
        {budgets && budgets.length > 0 && (
          <Panel title="Mức sử dụng ngân sách" sub={period.label}>
            <HBarList
              hidden={hidden}
              items={budgets.map((x, i): HBar => {
                const spent = Number(x.spent);
                const lim = x.limit === null ? null : Number(x.limit);
                const p = lim && lim > 0 ? (spent / lim) * 100 : null;
                const over = p !== null && p > 100;
                return {
                  key: x.key,
                  label: x.name,
                  value: spent,
                  percent: p ?? 0,
                  valueText: p === null ? "Chưa có hạn mức" : pctText(p, hidden),
                  color: over ? "var(--expense)" : (x.color ?? SERIES[i % SERIES.length]!),
                  danger: over,
                  sub: hidden ? MASK : `${formatMoney(x.spent, cur)}${lim !== null ? ` / ${formatMoney(x.limit, cur)}` : ""}${over ? " · Vượt hạn mức" : ""}`,
                  ariaLabel: `Ngân sách ${x.name} — mở các khoản chi tính vào hạn mức`,
                  onSelect: () => onOpen(x.filter),
                };
              })}
            />
          </Panel>
        )}
      </div>
      <TransactionForm key={formSeq} scope={scope} lookups={lookups} open={adding} initial={null} ownerLabel={ownerLabel} onClose={() => setAdding(false)} />
    </div>
  );
}

/** Chi theo tuần + Chi theo nguồn tiền (finance/breakdown). Dùng lại ở màn Tài khoản. */
export function BreakdownPanels({
  q,
  label,
  hidden,
  cur,
  month,
  onOpen,
  only,
}: {
  q: { data?: Breakdown; isPending: boolean; isError: boolean; error: unknown; refetch: () => unknown };
  label: string;
  hidden: boolean;
  cur: ReturnType<typeof currencyInfo>;
  month: TxnFilters["period"];
  onOpen: (f: TxnFilters) => void;
  only?: "accounts";
}) {
  const body = (render: (b: Breakdown) => ReactNode) =>
    q.isPending ? <LoadingBlock rows={4} /> : q.isError || !q.data ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : render(q.data);
  return (
    <>
      {only !== "accounts" && (
        <Panel title="Chi theo tuần" sub={label}>
          {body((b) => (
            <HBarList
              hidden={hidden}
              items={b.weeks.map(
                (w, _, all): HBar => ({
                  key: w.firstDay,
                  label: weekLabel(w.firstDay, w.lastDay, crossMonth(all)),
                  value: Number(w.expense),
                  valueText: money(w.expense, cur, hidden),
                  color: "var(--chart-out)",
                  ariaLabel: `Chi ${weekLabel(w.firstDay, w.lastDay, crossMonth(all))}: ${hidden ? "đang ẩn" : formatMoney(w.expense, cur)} — mở các khoản chi`,
                  onSelect: () => onOpen({ period: { kind: "range", from: w.firstDay, to: w.lastDay }, type: 1 }),
                  testId: `week-${w.firstDay}`,
                }),
              )}
            />
          ))}
        </Panel>
      )}
      <Panel title="Chi theo nguồn tiền" sub={label}>
        {body((b) => (
          <HBarList
            hidden={hidden}
            empty="Chưa có nguồn tiền"
            items={b.accounts
              .filter((a) => !a.isArchived || a.count > 0)
              .map(
                (a, i): HBar => ({
                  key: a.accountId,
                  label: (
                    <>
                      {a.name}
                      {a.isArchived && <span className="ml-1.5 text-xs text-muted">(lưu trữ)</span>}
                    </>
                  ),
                  value: Number(a.expense),
                  valueText: money(a.expense, cur, hidden),
                  color: a.color ?? SERIES[i % SERIES.length]!,
                  ariaLabel: `Chi từ ${a.name}: ${hidden ? "đang ẩn" : formatMoney(a.expense, cur)} — mở các khoản chi`,
                  onSelect: () => onOpen({ period: month, type: 1, accountId: a.accountId }),
                  testId: `acc-${a.accountId}`,
                }),
              )}
          />
        ))}
      </Panel>
    </>
  );
}
