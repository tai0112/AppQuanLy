"use client";

import { useMemo, type ReactNode } from "react";
import { ErrorState, LoadingBlock, Skeleton } from "@/components/ui/states";
import { Icon } from "@/components/shell/icons";
import { useMask } from "@/components/shell/shell";
import { periodOf } from "@/lib/period";
import { currencyInfo, formatMoney } from "@/lib/format";
import type { TxnFilters } from "@/lib/txn-filters";
import { useLookups, useSummary } from "./api";
import { HBarList, type HBar } from "./charts";
import { FinanceHeader, PeriodSelect } from "./finance-header";
import { DonutPanel } from "./overview-view";
import { useRestoreScroll } from "./back-nav";
import { categoryIcon, IconBadge, money, Panel, SERIES } from "./visual";
import type { ExpenseSlice, FinanceScope, Lookups } from "./types";

/**
 * Danh mục V4: Cơ cấu chi + Khoản thu của kỳ (mẫu), rồi cây danh mục thu / chi thật (màu, icon, nhóm cha / con, chưa phân loại) kèm số tiền
 * và số giao dịch trong kỳ (danh mục gốc gồm cả danh mục con). Bấm để xem giao dịch liên quan.
 */
export function CategoriesView({
  scope,
  period,
  onPeriod,
  onOpen,
  title,
  subtitle,
}: {
  scope: FinanceScope;
  period: string;
  onPeriod: (m: string) => void;
  onOpen: (f: TxnFilters) => void;
  title?: string;
  subtitle?: ReactNode;
}) {
  const lookups = useLookups(scope);
  if (lookups.isPending) return <LoadingBlock rows={6} />;
  if (lookups.isError) return <ErrorState error={lookups.error} onRetry={() => lookups.refetch()} />;
  return <Inner scope={scope} period={period} onPeriod={onPeriod} onOpen={onOpen} lookups={lookups.data} title={title} subtitle={subtitle} />;
}

function Inner({
  scope,
  period: m,
  onPeriod,
  onOpen,
  lookups,
  title,
  subtitle,
}: {
  scope: FinanceScope;
  period: string;
  onPeriod: (m: string) => void;
  onOpen: (f: TxnFilters) => void;
  lookups: Lookups;
  title?: string;
  subtitle?: ReactNode;
}) {
  const [hidden] = useMask();
  const p = useMemo(() => periodOf(m, lookups.settings.monthStartDay), [m, lookups.settings.monthStartDay]);
  const summary = useSummary(scope, p.from, p.toExclusive);
  useRestoreScroll(!!summary.data);
  const stats = new Map((summary.data?.categoryStats ?? []).map((x) => [x.categoryId, x]));
  const cats = lookups.categories;
  const cur = currencyInfo(lookups.settings.baseCurrency, lookups.currencies);
  const month: TxnFilters["period"] = { kind: "month", key: m };
  const s = summary.data;
  const uncategorized = s?.topExpenseCategories.find((x) => x.kind === "uncategorized");
  const openSlice = (x: ExpenseSlice) =>
    onOpen(x.kind === "category" ? { period: month, type: 1, categoryId: x.categoryId ?? undefined } : { period: month, type: 1, group: x.kind === "other" ? "other" : "uncategorized" });

  const incomeRoots = cats.filter((c) => c.type === 2 && !c.parentId);
  const incomeBars: HBar[] = incomeRoots.map((c, i) => {
    const st = stats.get(c.id);
    return {
      key: c.id,
      label: c.name,
      value: Number(st?.amount ?? 0),
      valueText: money(st?.amount ?? "0", cur, hidden),
      color: c.color ?? SERIES[(i + 5) % SERIES.length]!,
      ariaLabel: `Thu ${c.name}: ${hidden ? "đang ẩn" : formatMoney(st?.amount ?? "0", cur)} — mở danh sách`,
      onSelect: () => onOpen({ period: month, type: 2, categoryId: c.id }),
    };
  });

  const tree = (type: 1 | 2, heading: string) => {
    const roots = cats.filter((c) => c.type === type && !c.parentId);
    const total = type === 1 ? s?.expense : s?.income;
    return (
      <Panel title={heading} action={total !== undefined ? <b className={`money ${type === 1 ? "text-expense" : "text-income"}`}>{money(total, cur, hidden)}</b> : undefined}>
        {roots.length === 0 ? (
          <div className="v4-empty">Chưa có danh mục</div>
        ) : (
          <div className="mt-2.5">
            {roots.map((r) => {
              const kids = cats.filter((c) => c.parentId === r.id);
              const st = stats.get(r.id);
              return (
                <div key={r.id} className="border-b border-soft last:border-b-0">
                  <button type="button" className="v4-item !border-b-0" onClick={() => onOpen({ period: month, type, categoryId: r.id })} aria-label={`Xem giao dịch danh mục ${r.name} trong ${p.label}`}>
                    <IconBadge icon={categoryIcon(r.icon, type)} color={r.color ?? "var(--muted)"} />
                    <span className="min-w-0 flex-1 [overflow-wrap:anywhere]">
                      <b>{r.name}</b>
                      <small>{!s ? " " : st ? `${st.count} giao dịch` : "Chưa phát sinh"}</small>
                    </span>
                    {!s ? <Skeleton className="h-4 w-20" /> : <strong>{st ? money(st.amount, cur, hidden) : "—"}</strong>}
                    <Icon name="right" size={14} className="shrink-0 text-muted" />
                  </button>
                  {kids.length > 0 && (
                    <ul className="mb-2.5 ml-12 flex flex-wrap gap-1.5">
                      {kids.map((k) => (
                        <li key={k.id}>
                          <button type="button" onClick={() => onOpen({ period: month, type, categoryId: k.id })} className="tag-soft min-h-8 rounded-full px-2.5 text-sm hover:brightness-95">
                            {k.name}
                          </button>
                        </li>
                      ))}
                    </ul>
                  )}
                </div>
              );
            })}
            {type === 1 && uncategorized && (
              <button type="button" className="v4-item" onClick={() => onOpen({ period: month, type: 1, group: "uncategorized" })}>
                <IconBadge icon="cat" color="var(--chart-uncat)" />
                <span className="min-w-0 flex-1">
                  <b>Chưa phân loại</b>
                  <small>{uncategorized.count} giao dịch</small>
                </span>
                <strong>{money(uncategorized.amount, cur, hidden)}</strong>
                <Icon name="right" size={14} className="shrink-0 text-muted" />
              </button>
            )}
          </div>
        )}
      </Panel>
    );
  };

  return (
    <div>
      <FinanceHeader title={title} subtitle={subtitle} period={<PeriodSelect value={m} startDay={lookups.settings.monthStartDay} onChange={onPeriod} />} />
      {summary.isError && <ErrorState error={summary.error} onRetry={() => summary.refetch()} />}
      <div className="v4-grid equal">
        <DonutPanel s={s} cur={cur} hidden={hidden} label={p.label} onSlice={openSlice} onTotal={() => onOpen({ period: month, type: 1 })} />
        <Panel title="Khoản thu" sub={p.label}>
          {!s ? <LoadingBlock rows={3} /> : <HBarList items={incomeBars} hidden={hidden} empty="Chưa có danh mục thu" />}
        </Panel>
        {tree(1, "Danh mục chi")}
        {tree(2, "Danh mục thu")}
      </div>
      <p className="text-center text-xs text-muted">Số tiền của danh mục gốc gồm cả danh mục con, quy đổi về {cur.code}. Thêm / sửa danh mục trên ứng dụng.</p>
    </div>
  );
}
