"use client";

import { useId, useMemo, useState, type CSSProperties, type ReactNode } from "react";
import { ErrorState, LoadingBlock, Skeleton } from "@/components/ui/states";
import { Icon } from "@/components/shell/icons";
import { MaskToggle, useMask } from "@/components/shell/shell";
import { periodOf } from "@/lib/period";
import { currencyInfo, formatMoney, type CurrencyInfo } from "@/lib/format";
import { ALL_TIME, type TxnFilters } from "@/lib/txn-filters";
import { useBreakdown, useSummary, useTransactions, useTrends, useLookups } from "./api";
import { CashFlowChart, CashFlowLegend, cashFlowSub, ExpenseDonut } from "./charts";
import { FinanceHeader, PeriodSelect } from "./finance-header";
import { TransactionForm } from "./transaction-form";
import { TransactionDetail } from "./transaction-detail";
import { useRestoreScroll } from "./back-nav";
import { accountIcon, ACCOUNT_TYPE_LABEL, categoryIcon, IconBadge, LinkButton, MASK, money, Panel, RollingNumber, SERIES } from "./visual";
import { canCreateIn, type AccountBalance, type ExpenseSlice, type FinanceScope, type Lookups, type Txn } from "./types";

export interface OverviewProps {
  scope: FinanceScope;
  /** Kỳ đang xem ("YYYY-MM") — nơi dùng giữ để quay lại vẫn đúng kỳ. */
  period: string;
  onPeriod: (m: string) => void;
  /** Mở danh sách giao dịch với bộ lọc tương ứng (thẻ, cột, lát, nguồn tiền, "Xem tất cả"). */
  onOpen: (f: TxnFilters) => void;
  /** Có quyền số dư (Tài khoản). Thiếu quyền → lưới thu gọn, không thay số dư bằng 0. */
  showBalances?: boolean;
  ownerLabel?: string;
  /** Tiêu đề trang (cá nhân). Không có → hàng công cụ gọn (trong trang quản trị). */
  title?: string;
  subtitle?: ReactNode;
  onOpenAccounts?: () => void;
  onOpenCategories?: () => void;
  onSearch?: () => void;
}

/**
 * Tổng quan V4 dùng chung cá nhân + quản trị (FinanceScope):
 * - Hàng 1: thẻ số dư có tranh núi hoàng hôn (liên kết nguồn tiền) + khối ba phần Tổng thu / Tổng chi / Còn lại (Chi vượt thu khi âm)
 * - Hàng 2: Dòng tiền 6 kỳ + Cơ cấu chi (1,43 : 1)
 * - Hàng 3: 5 giao dịch gần đây trong kỳ + Nguồn tiền
 */
export function OverviewView(props: OverviewProps) {
  const lookups = useLookups(props.scope);
  if (lookups.isPending) return <LoadingBlock rows={5} />;
  if (lookups.isError) return <ErrorState error={lookups.error} onRetry={() => lookups.refetch()} />;
  return <Inner {...props} showBalances={props.showBalances ?? true} lookups={lookups.data} />;
}

/** Tranh núi hoàng hôn, mặt trời, sao, chim — SVG nội bộ, id gradient riêng từng lần dùng. Giữ tỷ lệ (mặt trời luôn tròn). */
export function SunsetArt() {
  const uid = useId().replace(/[^a-zA-Z0-9_-]/g, "");
  const sky = `sky-${uid}`;
  const fog = `fog-${uid}`;
  const sun = `sun-${uid}`;
  const glow = `glow-${uid}`;
  return (
    <svg className="v4-art" viewBox="0 0 440 180" preserveAspectRatio="xMaxYMid slice" aria-hidden focusable="false">
      <defs>
        <linearGradient id={sky} x2="1" y2=".4">
          <stop stopColor="#26204c" />
          <stop offset=".62" stopColor="var(--hero)" />
          <stop offset="1" stopColor="#f0a0a4" />
        </linearGradient>
        <linearGradient id={fog}>
          <stop stopColor="#211944" stopOpacity=".72" />
          <stop offset=".8" stopColor="#392050" stopOpacity="0" />
        </linearGradient>
        <linearGradient id={sun} x2="0" y2="1">
          <stop stopColor="#fff0cf" />
          <stop offset="1" stopColor="#ffc593" />
        </linearGradient>
        <radialGradient id={glow}>
          <stop stopColor="#ffdca8" stopOpacity=".75" />
          <stop offset=".45" stopColor="#ffb89a" stopOpacity=".28" />
          <stop offset="1" stopColor="#ffb89a" stopOpacity="0" />
        </radialGradient>
      </defs>
      <path fill={`url(#${sky})`} d="M0 0H440V180H0Z" />
      <g fill="#fff3dc">
        {STARS.map(([x, y, r], i) => (
          <path key={i} className="twinkle" style={{ "--i": i } as CSSProperties} transform={`translate(${x} ${y}) scale(${r})`} d="M0-8Q1-1 7 0Q1 1 0 8Q-1 1-7 0Q-1-1 0-8" />
        ))}
      </g>
      <g className="sunrise">
        <circle cx="370" cy="66" r="86" fill={`url(#${glow})`} />
        <circle cx="370" cy="66" r="29" fill={`url(#${sun})`} />
      </g>
      <path fill="#ffc2aa" opacity=".5" d="M200 137Q282 96 306 102T381 78L440 60V180H200Z" />
      <path fill="#8a4695" opacity=".55" d="M30 158Q170 152 244 122T320 110T440 74V180H0Z" />
      <path fill="#432e7a" opacity=".7" d="M0 150Q166 124 239 140T378 114L440 99V180H0Z" />
      <path fill="#221e48" opacity=".78" d="M0 138Q90 119 195 157T440 122V180H0Z" />
      <path fill={`url(#${fog})`} d="M0 0H440V180H0Z" />
      <path className="birds" d="M297 43q4-2 7 2 3-5 8-5m5-10q3-2 5 1 1-3 6-4" stroke="white" strokeWidth="1.6" strokeLinecap="round" fill="none" />
    </svg>
  );
}

/** Vị trí sao [x, y, cỡ] — nằm ngoài vùng chữ. */
const STARS: readonly (readonly [number, number, number])[] = [
  [258, 28, 0.7],
  [284, 82, 0.42],
  [336, 20, 0.5],
  [418, 24, 0.75],
  [272, 112, 0.34],
];

const ddmm = (iso: string) => {
  const d = new Date(iso);
  return `${d.getDate()}/${d.getMonth() + 1}`;
};

/** Một dòng giao dịch (gần đây / danh sách): icon danh mục, tên, ảnh, ngày · nguồn, số tiền ±. */
export function TxnRow({
  t,
  lookups,
  hidden,
  onClick,
  accountId,
  extra,
  rateMissing,
}: {
  t: Txn;
  lookups: Lookups;
  hidden: boolean;
  onClick: () => void;
  accountId?: string;
  extra?: ReactNode;
  /** Khoản thiếu tỷ giá (máy chủ đánh dấu): gắn nhãn để biết vì sao tổng hạn mức / tổng quy đổi không gồm nó. */
  rateMissing?: boolean;
}) {
  const cat = t.categoryId ? lookups.categories.find((c) => c.id === t.categoryId) : undefined;
  const parent = cat?.parentId ? lookups.categories.find((c) => c.id === cat.parentId) : undefined;
  const color = t.type === 3 ? "var(--brand-600)" : (cat?.color ?? parent?.color ?? (t.type === 2 ? "var(--income)" : "var(--expense)"));
  const icon = t.type === 3 ? "swap" : categoryIcon(cat?.icon ?? parent?.icon, t.type);
  const sign = t.type === 1 ? "−" : t.type === 2 ? "+" : accountId ? (t.toAccountId === accountId ? "+" : t.accountId === accountId ? "−" : "") : "";
  const cur = currencyInfo(t.currencyCode, lookups.currencies);
  const title = t.note?.trim() || (t.type === 3 ? "Chuyển khoản" : (t.categoryName ?? "Chưa phân loại"));
  const sub = [ddmm(t.occurredAt), t.type === 3 ? `${t.accountName ?? ""} → ${t.toAccountName ?? ""}` : t.accountName, t.note?.trim() ? (t.type === 3 ? null : (t.categoryName ?? "Chưa phân loại")) : null]
    .filter(Boolean)
    .join(" · ");
  return (
    <button type="button" className="v4-item" onClick={onClick} data-testid="txn-row">
      <IconBadge icon={icon} color={color} />
      <span className="min-w-0 flex-1 [overflow-wrap:anywhere]">
        <b>{title}</b>{" "}
        {t.imageCount ? (
          <span className="inline-flex items-center gap-0.5 align-middle text-muted" title={`${t.imageCount} ảnh`} aria-label={`${t.imageCount} ảnh`}>
            <Icon name="photo" size={15} />
            {t.imageCount > 1 && <span className="text-xs">{t.imageCount}</span>}
          </span>
        ) : null}
        {!t.editable && (
          <span className="ml-1 inline-flex align-middle text-muted" title={t.lockedReason ?? "Sửa trên ứng dụng"} aria-label={`Khoá: ${t.lockedReason ?? "sửa trên ứng dụng"}`}>
            <Icon name="lock" size={14} />
          </span>
        )}
        {rateMissing && (
          <span className="ml-1 inline-block rounded-md bg-amber-500/15 px-1.5 align-middle text-[11px] font-semibold text-amber-800 dark:text-amber-200" data-testid="rate-missing">
            Thiếu tỷ giá
          </span>
        )}
        <small>{sub}</small>
      </span>
      {extra}
      <strong className={t.type === 1 ? "text-expense" : t.type === 2 ? "text-income" : ""}>{hidden ? MASK : `${sign}${formatMoney(t.amount, cur)}`}</strong>
      <Icon name="right" size={14} className="shrink-0 text-muted" />
    </button>
  );
}

function Inner({
  scope,
  period: m,
  onPeriod,
  onOpen,
  showBalances,
  ownerLabel,
  lookups,
  title,
  subtitle,
  onOpenAccounts,
  onOpenCategories,
  onSearch,
}: OverviewProps & { showBalances: boolean; lookups: Lookups }) {
  const [adding, setAdding] = useState(false);
  const [formSeq, setFormSeq] = useState(0);
  const [detail, setDetail] = useState<Txn | null>(null);
  const [editing, setEditing] = useState<Txn | null>(null);
  const [hidden] = useMask();

  const startDay = lookups.settings.monthStartDay;
  const period = useMemo(() => periodOf(m, startDay), [m, startDay]);
  const summary = useSummary(scope, period.from, period.toExclusive);
  const breakdown = useBreakdown(scope, period.from, period.toExclusive);
  const trends = useTrends(scope, m, 6);
  const recent = useTransactions(scope, { from: period.from, to: period.toExclusive, page: 1, pageSize: 5 });
  const base = lookups.settings.baseCurrency;
  const cur = currencyInfo(base, lookups.currencies);
  const s = summary.data;
  const b = breakdown.data;
  const month: TxnFilters["period"] = { kind: "month", key: m };
  useRestoreScroll(!!s && !!trends.data && !!recent.data);

  const openSlice = (x: ExpenseSlice) =>
    onOpen(x.kind === "category" ? { period: month, type: 1, categoryId: x.categoryId ?? undefined } : { period: month, type: 1, group: x.kind === "other" ? "other" : "uncategorized" });
  const net = s ? Number(s.net) : 0;
  const accounts = (s?.accounts ?? []).filter((a) => !a.isArchived);
  const add = canCreateIn(scope) ? () => (setAdding(true), setFormSeq((n) => n + 1)) : undefined;
  const goAccounts = onOpenAccounts ?? (() => document.getElementById("ov-accounts")?.scrollIntoView({ behavior: "smooth", block: "start" }));

  return (
    <div>
      <FinanceHeader
        title={title}
        subtitle={subtitle}
        period={<PeriodSelect value={m} startDay={startDay} onChange={onPeriod} />}
        onSearch={onSearch}
        onAdd={add}
        addDisabled={!lookups.accounts.length}
      />

      {summary.isError ? (
        <ErrorState error={summary.error} onRetry={() => summary.refetch()} />
      ) : (
        <div className={`v4-grid ${showBalances ? "tops" : "single"}`}>
          {showBalances && (
            <section className="panel v4-hero anim-in" aria-label="Tổng số dư hiện tại" data-testid="hero-balance">
              <SunsetArt />
              <div className="flex items-center gap-1.5 text-[15px] opacity-95">
                Tổng số dư hiện tại
                <MaskToggle className="v4-fold !ml-0 text-white" testId="toggle-hide-amounts-hero" />
              </div>
              <button type="button" className="mt-1 mb-[15px] min-w-0 text-left" onClick={goAccounts} aria-label="Xem các nguồn tiền">
                {s === undefined ? <Skeleton className="h-10 w-52 bg-white/20" /> : (
                  <strong data-testid="total-balance">
                    <RollingNumber text={money(s.totalBalance ?? null, cur, hidden)} />
                  </strong>
                )}
              </button>
              <div>
                <button type="button" className="v4-hero-link" onClick={goAccounts}>
                  {accounts.length} nguồn tiền <Icon name="arrow" size={15} />
                </button>
              </div>
            </section>
          )}
          <section className="panel v4-metrics anim-in" aria-label={`Thu chi ${period.label}`} data-testid="flow-metrics">
            <Metric
              label="Tổng thu"
              icon="down"
              color="var(--income)"
              value={s ? money(s.income, cur, hidden) : undefined}
              hint={b ? `${b.incomeCount} giao dịch` : " "}
              onClick={() => onOpen({ period: month, type: 2 })}
              testId="metric-income"
            />
            <Metric
              label="Tổng chi"
              icon="up"
              color="var(--expense)"
              value={s ? money(s.expense, cur, hidden) : undefined}
              hint={b ? `${b.expenseCount} giao dịch` : " "}
              onClick={() => onOpen({ period: month, type: 1 })}
              testId="metric-expense"
            />
            <Metric
              label={net < 0 ? "Chi vượt thu" : "Còn lại"}
              icon="wallet"
              color={net < 0 ? "var(--expense)" : "var(--brand-600)"}
              value={s ? money(net < 0 ? s.net.replace(/^-/, "") : s.net, cur, hidden) : undefined}
              hint="Thu trừ chi"
              onClick={() => onOpen({ period: month, noTransfers: true })}
              testId="metric-net"
            />
          </section>
        </div>
      )}

      {s?.missingRateCurrencies.length ? (
        <p className="mb-[19px] rounded-xl border border-amber-500/30 bg-amber-500/10 px-3 py-2 text-sm text-amber-800 dark:text-amber-200" role="status">
          Chưa có tỷ giá cho {s.missingRateCurrencies.join(", ")} — các khoản này được cộng theo số gốc giống ứng dụng.
        </p>
      ) : null}

      <div className="v4-grid">
        <CashFlowPanel scope={scope} m={m} cur={cur} hidden={hidden} trends={trends} onOpen={onOpen} />
        <DonutPanel s={s} cur={cur} hidden={hidden} label={period.label} onSlice={openSlice} onTotal={() => onOpen({ period: month, type: 1 })} onDetail={onOpenCategories} />

        <Panel title="Giao dịch gần đây" action={<LinkButton onClick={() => onOpen(ALL_TIME)}>Xem tất cả</LinkButton>} className={showBalances ? "" : "col-span-full"}>
          <div className="mt-2.5">
            {recent.isPending ? (
              <LoadingBlock rows={4} />
            ) : recent.isError ? (
              <ErrorState error={recent.error} onRetry={() => recent.refetch()} />
            ) : recent.data.items.length === 0 ? (
              <div className="v4-empty">Chưa có giao dịch trong kỳ này</div>
            ) : (
              recent.data.items.map((t) => <TxnRow key={t.id} t={t} lookups={lookups} hidden={hidden} onClick={() => setDetail(t)} />)
            )}
          </div>
        </Panel>

        {showBalances && (
          <Panel title="Nguồn tiền" sub="Số dư hiện tại" action={onOpenAccounts ? <LinkButton onClick={onOpenAccounts}>Tài khoản</LinkButton> : undefined} id="ov-accounts">
            <SourcesList accounts={s ? accounts : undefined} total={s?.totalBalance} lookups={lookups} hidden={hidden} onOpen={(a) => onOpen({ period: { kind: "all" }, accountId: a.id })} />
          </Panel>
        )}
      </div>

      {s && <p className="text-center text-xs text-muted">Số liệu trên máy chủ. Dữ liệu chưa đồng bộ từ điện thoại sẽ chưa có ở đây.</p>}

      <TransactionDetail scope={scope} lookups={lookups} txn={detail} ownerLabel={ownerLabel} onClose={() => setDetail(null)} onEdit={(t) => (setDetail(null), setEditing(t), setFormSeq((n) => n + 1))} />
      <TransactionForm key={formSeq} scope={scope} lookups={lookups} open={adding || !!editing} initial={editing} ownerLabel={ownerLabel} onClose={() => (setAdding(false), setEditing(null))} />
    </div>
  );
}

function Metric({ label, icon, color, value, hint, onClick, testId }: { label: string; icon: "down" | "up" | "wallet"; color: string; value?: string; hint: string; onClick: () => void; testId: string }) {
  return (
    <button type="button" className="v4-metric hov" onClick={onClick} data-testid={testId} aria-label={value ? `${label}: ${value} — mở danh sách` : label}>
      <span className="v4-metric-label">
        <IconBadge icon={icon} color={color} small />
        {label}
      </span>
      {value === undefined ? (
        <Skeleton className="h-7 w-28" />
      ) : (
        <b className="money v4-wrap-money !text-left">
          <RollingNumber text={value} />
        </b>
      )}
      <small>{hint}</small>
    </button>
  );
}

/** Danh sách nguồn tiền + tổng cộng (dùng chung Tổng quan và Tài khoản). */
export function SourcesList({
  accounts,
  total,
  lookups,
  hidden,
  onOpen,
  showOpening,
}: {
  accounts?: AccountBalance[];
  total?: string | null;
  lookups: Lookups;
  hidden: boolean;
  onOpen: (a: AccountBalance) => void;
  /** Màn Tài khoản: thêm số dư ban đầu và quy đổi về tiền chính. */
  showOpening?: boolean;
}) {
  if (!accounts) return <LoadingBlock rows={3} />;
  if (!accounts.length) return <div className="v4-empty">Chưa có nguồn tiền</div>;
  const base = currencyInfo(lookups.settings.baseCurrency, lookups.currencies);
  return (
    <div className="mt-2.5">
      {accounts.map((a, i) => (
        <button key={a.id} type="button" className="v4-item" onClick={() => onOpen(a)} data-testid="account-row">
          <IconBadge icon={accountIcon(a.type, a.icon)} color={a.color ?? SERIES[i % SERIES.length]} />
          <span className="min-w-0 flex-1 [overflow-wrap:anywhere]">
            <b>{a.name}</b>
            <small>
              {ACCOUNT_TYPE_LABEL[a.type] ?? "Khác"}
              {a.currencyCode !== base.code ? ` · ${a.currencyCode}` : ""}
              {!a.includeInTotal ? " · Ngoài tổng" : ""}
              {a.isArchived ? " · Đã lưu trữ" : ""}
              {showOpening ? ` · Ban đầu ${money(a.openingBalance, currencyInfo(a.currencyCode, lookups.currencies), hidden)}` : ""}
            </small>
          </span>
          <span className="shrink-0 text-right">
            <strong className={a.balance.startsWith("-") ? "text-expense" : ""}>{money(a.balance, currencyInfo(a.currencyCode, lookups.currencies), hidden)}</strong>
            {showOpening && a.currencyCode !== base.code && a.balanceInBase && <small>≈ {money(a.balanceInBase, base, hidden)}</small>}
          </span>
          <Icon name="right" size={14} className="shrink-0 text-muted" />
        </button>
      ))}
      {total != null && (
        <div className="mt-[18px] flex items-center justify-between gap-3 font-bold">
          <span>Tổng cộng</span>
          <span className="money" data-testid="sources-total">
            {money(total, base, hidden)}
          </span>
        </div>
      )}
    </div>
  );
}

export function CashFlowPanel({
  m,
  cur,
  hidden,
  trends,
  onOpen,
}: {
  scope: FinanceScope;
  m: string;
  cur: CurrencyInfo;
  hidden: boolean;
  trends: ReturnType<typeof useTrends>;
  onOpen: (f: TxnFilters) => void;
}) {
  return (
    <Panel title="Dòng tiền" sub={trends.data ? cashFlowSub(trends.data.points, cur) : "6 tháng gần nhất"} action={<CashFlowLegend />}>
      {trends.isPending ? (
        <div className="mt-4">
          <LoadingBlock rows={4} />
        </div>
      ) : trends.isError ? (
        <ErrorState error={trends.error} onRetry={() => trends.refetch()} />
      ) : (
        <CashFlowChart points={trends.data.points} cur={cur} activeKey={m} hidden={hidden} onSelect={(key, type) => onOpen({ period: { kind: "month", key }, ...(type ? { type } : { noTransfers: true }) })} />
      )}
    </Panel>
  );
}

export function DonutPanel({
  s,
  cur,
  hidden,
  label,
  onSlice,
  onTotal,
  onDetail,
}: {
  s?: { topExpenseCategories: ExpenseSlice[]; expense: string };
  cur: CurrencyInfo;
  hidden: boolean;
  label: string;
  onSlice: (x: ExpenseSlice) => void;
  onTotal: () => void;
  onDetail?: () => void;
}) {
  return (
    <Panel title="Cơ cấu chi" sub={label} action={onDetail ? <LinkButton onClick={onDetail}>Chi tiết</LinkButton> : undefined}>
      {!s ? (
        <div className="mt-4">
          <LoadingBlock rows={4} />
        </div>
      ) : s.expense === "0" || s.topExpenseCategories.length === 0 ? (
        <div className="v4-empty">Chưa có khoản chi trong kỳ này</div>
      ) : (
        <ExpenseDonut slices={s.topExpenseCategories} total={s.expense} cur={cur} hidden={hidden} onSelect={onSlice} onSelectTotal={onTotal} />
      )}
    </Panel>
  );
}
