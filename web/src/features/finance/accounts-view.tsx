"use client";

import { useMemo, type ReactNode } from "react";
import { ErrorState, LoadingBlock } from "@/components/ui/states";
import { useMask } from "@/components/shell/shell";
import { currencyInfo } from "@/lib/format";
import { periodOf } from "@/lib/period";
import type { TxnFilters } from "@/lib/txn-filters";
import { useAccounts, useBreakdown, useLookups } from "./api";
import { BreakdownPanels } from "./analysis-view";
import { FinanceHeader, PeriodSelect } from "./finance-header";
import { SourcesList } from "./overview-view";
import { useRestoreScroll } from "./back-nav";
import { Panel } from "./visual";
import type { FinanceScope } from "./types";

/**
 * Tài khoản V4: mọi nguồn tiền (kể cả lưu trữ / ngoài tổng) với số dư hiện tại — cùng công thức với ứng dụng — và "Chi theo nguồn tiền" của kỳ.
 * Bấm một nguồn → toàn bộ lịch sử của riêng nguồn đó (gồm chuyển khoản vào / ra hai chiều; chuyển khoản không tính thu chi).
 */
export function AccountsView({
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
  const q = useAccounts(scope);
  const [hidden] = useMask();
  const startDay = lookups.data?.settings.monthStartDay ?? 1;
  const p = useMemo(() => periodOf(period, startDay), [period, startDay]);
  const breakdown = useBreakdown(scope, p.from, p.toExclusive, !!lookups.data);
  useRestoreScroll(!!q.data && !!breakdown.data);
  if (q.isPending || lookups.isPending) return <LoadingBlock rows={5} />;
  if (lookups.isError) return <ErrorState error={lookups.error} onRetry={() => lookups.refetch()} />;
  if (q.isError) return <ErrorState error={q.error} onRetry={() => q.refetch()} />;
  const accounts = q.data.accounts ?? [];
  const cur = currencyInfo(lookups.data.settings.baseCurrency, lookups.data.currencies);
  return (
    <div>
      <FinanceHeader title={title} subtitle={subtitle} period={<PeriodSelect value={period} startDay={startDay} onChange={onPeriod} />} />
      {q.data.missingRateCurrencies.length ? (
        <p className="mb-[19px] rounded-xl border border-amber-500/30 bg-amber-500/10 px-3 py-2 text-sm text-amber-800 dark:text-amber-200">
          Thiếu tỷ giá {q.data.missingRateCurrencies.join(", ")} → cộng theo số gốc như ứng dụng.
        </p>
      ) : null}
      <div className="v4-grid equal">
        <Panel title="Số dư hiện tại" sub="Chọn nguồn để xem toàn bộ lịch sử">
          <SourcesList accounts={accounts} total={q.data.totalBalance} lookups={lookups.data} hidden={hidden} showOpening onOpen={(a) => onOpen({ period: { kind: "all" }, accountId: a.id })} />
        </Panel>
        <BreakdownPanels q={breakdown} label={p.label} hidden={hidden} cur={cur} month={{ kind: "month", key: period }} onOpen={onOpen} only="accounts" />
      </div>
      <p className="text-center text-xs text-muted">Số dư = số dư ban đầu + thu − chi ± chuyển khoản ± hũ tiết kiệm ± công nợ. Tổng cộng gồm các nguồn chưa lưu trữ và được tính vào tổng. Thêm / sửa nguồn tiền trên ứng dụng.</p>
    </div>
  );
}
