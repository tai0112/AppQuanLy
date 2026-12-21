"use client";

import { Suspense, useCallback } from "react";
import { useRouter, useSearchParams } from "next/navigation";
import { useSession } from "@/components/providers";
import { ErrorState, LoadingBlock } from "@/components/ui/states";
import { BffError } from "@/lib/bff";
import { monthPeriod, type TxnFilters } from "@/lib/txn-filters";
import { useLookups } from "./api";
import { OverviewView } from "./overview-view";
import { AnalysisView } from "./analysis-view";
import { TransactionsView } from "./transactions-view";
import { CategoriesView } from "./categories-view";
import { AccountsView } from "./accounts-view";
import { rememberBack, takeBack, useBackEntry } from "./back-nav";
import { transactionsHref, useUrlFilters, useUrlPeriod } from "./url-state";
import type { FinanceScope } from "./types";

/** Các màn tài chính cá nhân: trạng thái (kỳ, bộ lọc) nằm trên URL → nút Quay lại giữ đúng ngữ cảnh. */
function WithSettings({ children }: { children: (scope: FinanceScope, startDay: number) => React.ReactNode }) {
  const { session } = useSession();
  const scope: FinanceScope = { kind: "me", userId: session.userId };
  const lookups = useLookups(scope);
  if (lookups.isPending) return <LoadingBlock rows={6} />;
  if (lookups.isError) return <ErrorState error={lookups.error} onRetry={() => lookups.refetch()} />;
  return <>{children(scope, lookups.data.settings.monthStartDay)}</>;
}

const suspended = (node: React.ReactNode) => <Suspense fallback={<LoadingBlock rows={6} />}>{node}</Suspense>;

const PAGE_LABEL: Record<string, string> = { "/app": "Tổng quan", "/app/analysis": "Phân tích", "/app/accounts": "Tài khoản", "/app/categories": "Danh mục" };

/** Điều hướng chung của màn cá nhân: mở danh sách (nhớ trang + cuộn để quay lại), tìm kiếm, sang tài khoản / danh mục. */
function useNav() {
  const router = useRouter();
  const { can } = useSession();
  const open = useCallback(
    (f: TxnFilters) => {
      rememberBack(PAGE_LABEL[window.location.pathname] ?? "");
      router.push(transactionsHref(f, true));
    },
    [router],
  );
  return {
    open,
    search: () => router.push("/app/transactions?p=all&focus=1"),
    accounts: can("TAI_CHINH.TAI_KHOAN") ? () => router.push("/app/accounts") : undefined,
    categories: (m: string) => router.push(`/app/categories?m=${m}`),
  };
}

export function PersonalOverview() {
  const { can, session } = useSession();
  return suspended(
    <WithSettings>
      {(scope, startDay) => <OverviewInner scope={scope} startDay={startDay} name={session.displayName} showBalances={can("TAI_CHINH.TAI_KHOAN")} />}
    </WithSettings>,
  );
}

function OverviewInner({ scope, startDay, showBalances, name }: { scope: FinanceScope; startDay: number; showBalances: boolean; name: string }) {
  const [m, setM] = useUrlPeriod(startDay);
  const nav = useNav();
  return (
    <OverviewView
      scope={scope}
      period={m}
      onPeriod={setM}
      onOpen={nav.open}
      showBalances={showBalances}
      title="Tổng quan"
      subtitle={`Tài chính của ${name}`}
      onSearch={nav.search}
      onOpenAccounts={nav.accounts}
      onOpenCategories={() => nav.categories(m)}
    />
  );
}

export function PersonalAnalysis() {
  const { session } = useSession();
  return suspended(<WithSettings>{(scope, startDay) => <AnalysisInner scope={scope} startDay={startDay} name={session.displayName} />}</WithSettings>);
}

function AnalysisInner({ scope, startDay, name }: { scope: FinanceScope; startDay: number; name: string }) {
  const [m, setM] = useUrlPeriod(startDay);
  const nav = useNav();
  return <AnalysisView scope={scope} period={m} onPeriod={setM} onOpen={nav.open} title="Phân tích" subtitle={name} onSearch={nav.search} onOpenCategories={() => nav.categories(m)} />;
}

export function PersonalTransactions() {
  const { session } = useSession();
  return suspended(<WithSettings>{(scope, startDay) => <TransactionsInner scope={scope} startDay={startDay} name={session.displayName} />}</WithSettings>);
}

function TransactionsInner({ scope, startDay, name }: { scope: FinanceScope; startDay: number; name: string }) {
  // Mặc định cá nhân giữ như trước: kỳ hiện tại (xoá lọc → toàn bộ lịch sử)
  const [f, setF] = useUrlFilters(monthPeriod(startDay));
  const sp = useSearchParams();
  const router = useRouter();
  const back = useBackEntry();
  const fromChart = sp.get("back") === "1" && back;
  return (
    <TransactionsView
      scope={scope}
      filters={f}
      onFilters={setF}
      title="Giao dịch"
      subtitle={name}
      autoFocusSearch={sp.get("focus") === "1"}
      backLabel={fromChart ? back.label : undefined}
      onBack={
        fromChart
          ? () => {
              const b = takeBack();
              router.push(b?.href ?? "/app");
            }
          : undefined
      }
    />
  );
}

export function PersonalCategories() {
  const { session } = useSession();
  return suspended(<WithSettings>{(scope, startDay) => <CategoriesInner scope={scope} startDay={startDay} name={session.displayName} />}</WithSettings>);
}

function CategoriesInner({ scope, startDay, name }: { scope: FinanceScope; startDay: number; name: string }) {
  const [m, setM] = useUrlPeriod(startDay);
  const nav = useNav();
  return <CategoriesView scope={scope} period={m} onPeriod={setM} onOpen={nav.open} title="Danh mục" subtitle={name} />;
}

export function PersonalAccounts() {
  const { session, can } = useSession();
  if (!can("TAI_CHINH.TAI_KHOAN")) return <ErrorState error={new BffError(403, "FORBIDDEN", "Chức năng Tài khoản chưa được cấp")} />;
  return suspended(<WithSettings>{(scope, startDay) => <AccountsInner scope={scope} startDay={startDay} name={session.displayName} />}</WithSettings>);
}

function AccountsInner({ scope, startDay, name }: { scope: FinanceScope; startDay: number; name: string }) {
  const [m, setM] = useUrlPeriod(startDay);
  const nav = useNav();
  return <AccountsView scope={scope} period={m} onPeriod={setM} onOpen={nav.open} title="Tài khoản" subtitle={name} />;
}
