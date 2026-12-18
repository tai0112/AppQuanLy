"use client";

import { useMemo, useState } from "react";
import { Card, EmptyState, ErrorState, LoadingBlock, Skeleton, Badge } from "@/components/ui/states";
import { Button } from "@/components/ui/button";
import { IconEye, IconEyeOff, IconImage, IconPlus, IconSwap } from "@/components/shell/icons";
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

const MASK_MONEY = "••••••••";

/**
 * Tổng quan V3 dùng chung cá nhân + quản trị:
 * - Hàng 1: Số dư nổi bật (5/12) + Khối dòng tiền trong kỳ Thu / Chi / Còn lại (7/12)
 * - Hàng 2: Cột đôi 6 kỳ (7/12) + Vòng tròn cơ cấu chi (5/12)
 * - Hàng 3: 5 giao dịch gần đây (7/12) + Nguồn tiền (5/12)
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
  const [hideAmounts, setHideAmounts] = useState(false);

  const startDay = lookups.settings.monthStartDay;
  const period = useMemo(() => periodOf(m, startDay), [m, startDay]);
  const summary = useSummary(scope, period.from, period.toExclusive);
  const trends = useTrends(scope, m, 6);
  const recent = useTransactions(scope, { allTime: true, page: 1, pageSize: 5 });
  const base = lookups.settings.baseCurrency;
  const cur = currencyInfo(base, lookups.currencies);
  const s = summary.data;
  const month: TxnFilters["period"] = { kind: "month", key: m };

  const catColorMap = useMemo(() => {
    const map = new Map<string, string>();
    for (const c of lookups.categories) if (c.color) map.set(c.id, c.color);
    return map;
  }, [lookups.categories]);

  // So sánh với kỳ liền trước (nếu có trong dữ liệu 6 kỳ và mẫu số > 0)
  const prevDelta = useMemo(() => {
    const pts = trends.data?.points;
    if (!pts || pts.length < 2) return null;
    const idx = pts.findIndex((p) => p.key === m);
    if (idx <= 0) return null;
    const prev = pts[idx - 1]!;
    const curPt = pts[idx]!;
    const calc = (nowStr: string, prevStr: string) => {
      const p = Number(prevStr);
      const n = Number(nowStr);
      if (!(p > 0)) return null;
      return ((n - p) / p) * 100;
    };
    return {
      income: calc(curPt.income, prev.income),
      expense: calc(curPt.expense, prev.expense),
    };
  }, [trends.data?.points, m]);

  const includedCount = (s?.accounts ?? lookups.accounts).filter((a) => a.includeInTotal && !a.isArchived).length;

  const openSlice = (x: ExpenseSlice) =>
    onOpen(x.kind === "category" ? { period: month, type: 1, categoryId: x.categoryId ?? undefined } : { period: month, type: 1, group: x.kind === "other" ? "other" : "uncategorized" });

  const netNegative = s ? Number(s.net) < 0 : false;
  const recentItems = recent.data?.items.slice(0, 5) ?? [];

  return (
    <div className="flex flex-col gap-5">
      {/* Thanh điều khiển kỳ + nút ẩn số tiền (khi không có thẻ số dư) + thêm nhanh */}
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div className="flex flex-wrap items-center gap-2">
          <PeriodPicker value={m} startDay={startDay} onChange={onPeriod} />
          <span className="text-sm text-muted sm:hidden">{period.label}</span>
        </div>
        <div className="flex items-center gap-2">
          {!showBalances && (
            <Button
              type="button"
              variant="secondary"
              size="sm"
              onClick={() => setHideAmounts((v) => !v)}
              aria-label={hideAmounts ? "Hiện số tiền" : "Ẩn số tiền"}
              aria-pressed={hideAmounts}
              data-testid="toggle-hide-amounts"
              className="min-h-10"
            >
              {hideAmounts ? <IconEyeOff className="size-4" /> : <IconEye className="size-4" />}
              <span className="hidden sm:inline">{hideAmounts ? "Hiện số" : "Ẩn số"}</span>
            </Button>
          )}
          {canCreateIn(scope) && (
            <Button onClick={() => (setAdding(true), setFormSeq((n) => n + 1))} disabled={!lookups.accounts.length} className="min-h-10">
              <IconPlus className="size-4" />
              <span>Thêm thu / chi</span>
            </Button>
          )}
        </div>
      </div>

      {/* Hàng 1: Số dư nổi bật (5/12) + Khối Thu / Chi / Còn lại theo kỳ (7/12) */}
      {summary.isError ? (
        <ErrorState error={summary.error} onRetry={() => summary.refetch()} />
      ) : (
        <div className="grid grid-cols-1 gap-4 lg:grid-cols-12">
          {showBalances && (
            <section
              aria-label="Tổng số dư hiện tại"
              className="anim-in relative flex min-h-[144px] flex-col justify-between overflow-hidden rounded-[20px] bg-gradient-to-br from-[var(--balance)] to-[var(--balance-end)] p-5 text-white shadow-sm lg:col-span-5"
            >
              {/* Nét cong trang trí mờ ở mép phải, không đè lên số dư */}
              <svg viewBox="0 0 180 180" className="pointer-events-none absolute -right-8 -bottom-10 size-44 text-white/10" aria-hidden>
                <circle cx="110" cy="110" r="76" fill="none" stroke="currentColor" strokeWidth="1.5" />
                <circle cx="122" cy="122" r="54" fill="none" stroke="currentColor" strokeWidth="1.5" />
              </svg>

              <div className="relative z-10 flex items-center justify-between gap-2">
                <span className="text-sm font-medium text-white/85">Tổng số dư hiện tại</span>
                <button
                  type="button"
                  onClick={() => setHideAmounts((v) => !v)}
                  aria-label={hideAmounts ? "Hiện số tiền" : "Ẩn số tiền"}
                  aria-pressed={hideAmounts}
                  data-testid="toggle-hide-amounts"
                  className="grid size-10 place-items-center rounded-xl bg-white/10 text-white transition-colors hover:bg-white/20"
                  title={hideAmounts ? "Hiện số tiền" : "Ẩn số tiền"}
                >
                  {hideAmounts ? <IconEyeOff className="size-[18px]" /> : <IconEye className="size-[18px]" />}
                </button>
              </div>

              <button
                type="button"
                onClick={() => document.getElementById("ov-accounts")?.scrollIntoView({ behavior: "smooth", block: "start" })}
                className="relative z-10 my-1 min-w-0 rounded-xl text-left transition-opacity hover:opacity-95"
              >
                <span className="sr-only">Tổng số dư hiện tại: </span>
                <div className="min-w-0 break-words [&_.money]:whitespace-normal [&_.money]:[overflow-wrap:anywhere]">
                  {s === undefined ? (
                    <Skeleton className="h-9 w-44 bg-white/20" />
                  ) : hideAmounts ? (
                    <span className="money block text-left text-[28px] leading-tight font-semibold tracking-tight sm:text-[34px]">
                      {MASK_MONEY} {cur.symbol}
                    </span>
                  ) : (
                    <Money value={s.totalBalance ?? null} code={base} currencies={lookups.currencies} className="block text-left text-[28px] leading-tight font-semibold tracking-tight sm:text-[34px]" />
                  )}
                </div>
                <p className="mt-1.5 text-xs text-white/75">
                  {includedCount} nguồn tiền đang tính · Không phụ thuộc kỳ đang xem
                </p>
              </button>
            </section>
          )}

          <div className={`surface anim-in flex flex-col justify-between rounded-[20px] p-5 shadow-sm ${showBalances ? "lg:col-span-7" : "lg:col-span-12"}`}>
            <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
              <h2 className="text-sm font-semibold">Dòng tiền trong kỳ</h2>
              <span className="text-xs text-muted">
                {period.label}
                {s ? ` · ${s.transactionCount} giao dịch` : ""}
              </span>
            </div>

            <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 sm:gap-0 sm:divide-x sm:divide-[var(--border)]">
              {/* Thu */}
              <button
                type="button"
                onClick={() => onOpen({ period: month, type: 2 })}
                className="group min-w-0 rounded-xl p-2 text-left transition-colors hover:bg-black/[0.03] sm:rounded-l-xl sm:rounded-r-none sm:pr-4 dark:hover:bg-white/[0.04]"
              >
                <span className="block text-xs text-muted">Thu trong kỳ</span>
                <div className="mt-1 min-w-0 break-words [&_.money]:whitespace-normal [&_.money]:[overflow-wrap:anywhere]">
                  {s === undefined ? (
                    <Skeleton className="h-7 w-28" />
                  ) : hideAmounts ? (
                    <span className="money block text-left text-xl font-semibold text-income sm:text-[22px]">{MASK_MONEY}</span>
                  ) : (
                    <Money value={s.income} code={base} currencies={lookups.currencies} tone="income" sign className="block text-left text-xl font-semibold sm:text-[22px]" />
                  )}
                </div>
                {prevDelta?.income != null && !hideAmounts && <DeltaText pct={prevDelta.income} />}
              </button>

              {/* Chi */}
              <button
                type="button"
                onClick={() => onOpen({ period: month, type: 1 })}
                className="group min-w-0 rounded-xl p-2 text-left transition-colors hover:bg-black/[0.03] sm:rounded-none sm:px-4 dark:hover:bg-white/[0.04]"
              >
                <span className="block text-xs text-muted">Chi trong kỳ</span>
                <div className="mt-1 min-w-0 break-words [&_.money]:whitespace-normal [&_.money]:[overflow-wrap:anywhere]">
                  {s === undefined ? (
                    <Skeleton className="h-7 w-28" />
                  ) : hideAmounts ? (
                    <span className="money block text-left text-xl font-semibold text-expense sm:text-[22px]">{MASK_MONEY}</span>
                  ) : (
                    <Money value={s.expense === "0" ? "0" : `-${s.expense}`} code={base} currencies={lookups.currencies} tone="expense" className="block text-left text-xl font-semibold sm:text-[22px]" />
                  )}
                </div>
                {prevDelta?.expense != null && !hideAmounts && <DeltaText pct={prevDelta.expense} />}
              </button>

              {/* Còn lại / Chi vượt thu */}
              <button
                type="button"
                onClick={() => onOpen({ period: month })}
                className="col-span-2 min-w-0 rounded-xl border-t border-soft p-2 pt-3 text-left transition-colors hover:bg-black/[0.03] sm:col-span-1 sm:rounded-l-none sm:rounded-r-xl sm:border-t-0 sm:pt-2 sm:pl-4 dark:hover:bg-white/[0.04]"
              >
                <span className={`block text-xs ${netNegative ? "font-medium text-expense" : "text-muted"}`}>
                  {netNegative ? "Chi vượt thu" : "Còn lại"}
                  <span className="sr-only"> (Chênh lệch)</span>
                </span>
                <div className="mt-1 min-w-0 break-words [&_.money]:whitespace-normal [&_.money]:[overflow-wrap:anywhere]">
                  {s === undefined ? (
                    <Skeleton className="h-7 w-28" />
                  ) : hideAmounts ? (
                    <span className="money block text-left text-xl font-semibold sm:text-[22px]">{MASK_MONEY}</span>
                  ) : (
                    <Money value={s.net} code={base} currencies={lookups.currencies} tone="auto" sign className="block text-left text-xl font-semibold sm:text-[22px]" />
                  )}
                </div>
                <span className="mt-0.5 block text-[11px] text-muted">Thu, chi &amp; chuyển khoản</span>
              </button>
            </div>
          </div>
        </div>
      )}

      {s?.missingRateCurrencies.length ? (
        <p className="rounded-xl border border-amber-500/30 bg-amber-500/10 px-3 py-2 text-sm text-amber-800 dark:text-amber-200">
          Chưa có tỷ giá cho {s.missingRateCurrencies.join(", ")} — các khoản này được cộng theo số gốc giống ứng dụng.
        </p>
      ) : null}

      {/* Hàng 2: Cột đôi 6 kỳ (7/12) + Cơ cấu chi (5/12) */}
      <div className="grid grid-cols-1 gap-4 lg:grid-cols-12">
        <Card className="rounded-[20px] lg:col-span-7">
          <ChartHeader title="Thu chi 6 kỳ gần nhất" hint="Bấm cột hoặc tên kỳ để mở danh sách giao dịch" />
          {trends.isPending ? (
            <LoadingBlock rows={4} />
          ) : trends.isError ? (
            <ErrorState error={trends.error} onRetry={() => trends.refetch()} />
          ) : (
            <TrendChart
              points={trends.data.points}
              cur={cur}
              activeKey={m}
              hidden={hideAmounts}
              onSelect={(key, type) => onOpen({ period: { kind: "month", key }, type })}
            />
          )}
        </Card>

        <Card className="rounded-[20px] lg:col-span-5">
          <ChartHeader title="Cơ cấu chi trong kỳ" hint="Bấm lát, chú giải hoặc tâm để mở danh sách" />
          {!s ? (
            <LoadingBlock rows={4} />
          ) : s.topExpenseCategories.length === 0 || s.expense === "0" ? (
            <EmptyState title="Chưa có khoản chi trong kỳ này">Biểu đồ sẽ hiện khi có khoản chi.</EmptyState>
          ) : (
            <ExpenseDonut
              slices={s.topExpenseCategories}
              total={s.expense}
              cur={cur}
              hidden={hideAmounts}
              onSelect={openSlice}
              onSelectTotal={() => onOpen({ period: month, type: 1 })}
            />
          )}
        </Card>
      </div>

      {/* Hàng 3: 5 giao dịch gần đây (7/12) + Các nguồn tiền (5/12) */}
      <div className="grid grid-cols-1 gap-4 lg:grid-cols-12">
        <Card className={`rounded-[20px] ${showBalances ? "lg:col-span-7" : "lg:col-span-12"}`}>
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
          ) : recentItems.length === 0 ? (
            <EmptyState title="Chưa có giao dịch nào" />
          ) : (
            <ul className="divide-y divide-[var(--border)]">
              {recentItems.map((t) => {
                const catColor = t.categoryId ? catColorMap.get(t.categoryId) : undefined;
                const dotColor = t.type === 3 ? "var(--color-brand-600)" : (catColor ?? (t.type === 2 ? "var(--income)" : "var(--expense)"));
                return (
                  <li key={t.id}>
                    <button
                      type="button"
                      onClick={() => setDetail(t)}
                      className="flex min-h-13 w-full items-center justify-between gap-3 rounded-lg px-1 py-2 text-left text-sm transition-colors hover:bg-black/[0.025] dark:hover:bg-white/[0.03]"
                    >
                      <span className="flex min-w-0 items-center gap-3">
                        <span
                          className="grid size-8 shrink-0 place-items-center rounded-xl surface-2 text-xs font-semibold"
                          style={{ color: dotColor }}
                          aria-hidden
                        >
                          {t.type === 3 ? (
                            <IconSwap className="size-4" />
                          ) : (
                            <span className="size-2.5 rounded-full" style={{ background: dotColor }} />
                          )}
                        </span>
                        <span className="min-w-0">
                          <span className="flex items-center gap-1.5">
                            <span className="truncate font-medium">
                              {t.type === 3 ? "Chuyển khoản" : (t.categoryName ?? "Chưa phân loại")}
                            </span>
                            {t.imageCount != null && t.imageCount > 0 && (
                              <span className="inline-flex shrink-0 items-center gap-0.5 rounded-md surface-2 px-1.5 py-0.5 text-[11px] text-muted" title={`${t.imageCount} ảnh đính kèm`}>
                                <IconImage className="size-3" />
                                {t.imageCount}
                              </span>
                            )}
                          </span>
                          <span className="block truncate text-xs text-muted">
                            {formatDateTime(t.occurredAt)} · {t.accountName}
                            {t.type === 3 && t.toAccountName ? ` → ${t.toAccountName}` : ""}
                          </span>
                        </span>
                      </span>
                      {hideAmounts ? (
                        <span className="money shrink-0 text-sm font-medium text-muted">{MASK_MONEY}</span>
                      ) : (
                        <Money
                          value={(t.type === 1 ? "-" : t.type === 2 ? "+" : "") + t.amount}
                          code={t.currencyCode}
                          currencies={lookups.currencies}
                          tone={t.type === 1 ? "expense" : t.type === 2 ? "income" : undefined}
                          className="shrink-0 font-medium"
                        />
                      )}
                    </button>
                  </li>
                );
              })}
            </ul>
          )}
        </Card>

        {showBalances && (
          <Card className="rounded-[20px] lg:col-span-5">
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
                    <button
                      type="button"
                      onClick={() => onOpen({ period: { kind: "all" }, accountId: a.id })}
                      className="flex min-h-13 w-full items-center justify-between gap-3 rounded-lg px-1 py-2 text-left text-sm transition-colors hover:bg-black/[0.025] dark:hover:bg-white/[0.03]"
                    >
                      <span className="min-w-0">
                        <span className="flex items-center gap-2">
                          <span className="size-2.5 shrink-0 rounded-full" style={{ background: a.color ?? "var(--muted)" }} aria-hidden />
                          <span className="truncate font-medium">{a.name}</span>
                        </span>
                        <span className="mt-0.5 flex flex-wrap items-center gap-1.5 pl-4 text-[11px] text-muted">
                          <span>{a.currencyCode}</span>
                          <span>·</span>
                          <span>{a.includeInTotal ? "Tính vào tổng" : "Ngoài tổng"}</span>
                          {a.isArchived && <Badge>Lưu trữ</Badge>}
                        </span>
                      </span>
                      {hideAmounts ? (
                        <span className="money shrink-0 font-medium text-muted">{MASK_MONEY}</span>
                      ) : (
                        <Money value={a.balance} code={a.currencyCode} currencies={lookups.currencies} className="shrink-0 font-medium" />
                      )}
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

function DeltaText({ pct }: { pct: number }) {
  const sign = pct > 0 ? "+" : "";
  const formatted = `${sign}${pct.toLocaleString("vi-VN", { maximumFractionDigits: 1 })}%`;
  return <span className="mt-0.5 block text-[11px] text-muted">{formatted} so với kỳ trước</span>;
}
