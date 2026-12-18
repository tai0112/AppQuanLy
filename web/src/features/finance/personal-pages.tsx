"use client";

import { Suspense } from "react";
import { useRouter } from "next/navigation";
import { useSession } from "@/components/providers";
import { ErrorState, LoadingBlock } from "@/components/ui/states";
import { monthPeriod } from "@/lib/txn-filters";
import { useLookups } from "./api";
import { OverviewView } from "./overview-view";
import { TransactionsView } from "./transactions-view";
import { CategoriesView } from "./categories-view";
import { AccountsView } from "./accounts-view";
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

export function PersonalOverview() {
  const { can } = useSession();
  const router = useRouter();
  return suspended(
    <WithSettings>
      {(scope, startDay) => <OverviewInner scope={scope} startDay={startDay} showBalances={can("TAI_CHINH.TAI_KHOAN")} onOpen={(f) => router.push(transactionsHref(f))} />}
    </WithSettings>,
  );
}

function OverviewInner({ scope, startDay, showBalances, onOpen }: { scope: FinanceScope; startDay: number; showBalances: boolean; onOpen: Parameters<typeof OverviewView>[0]["onOpen"] }) {
  const [m, setM] = useUrlPeriod(startDay);
  return <OverviewView scope={scope} period={m} onPeriod={setM} onOpen={onOpen} showBalances={showBalances} />;
}

export function PersonalTransactions() {
  return suspended(<WithSettings>{(scope, startDay) => <TransactionsInner scope={scope} startDay={startDay} />}</WithSettings>);
}

function TransactionsInner({ scope, startDay }: { scope: FinanceScope; startDay: number }) {
  // Mặc định cá nhân giữ như trước: kỳ hiện tại (xoá lọc → toàn bộ lịch sử)
  const [f, setF] = useUrlFilters(monthPeriod(startDay));
  return <TransactionsView scope={scope} filters={f} onFilters={setF} />;
}

export function PersonalCategories() {
  const router = useRouter();
  return suspended(<WithSettings>{(scope, startDay) => <CategoriesInner scope={scope} startDay={startDay} onOpen={(f) => router.push(transactionsHref(f))} />}</WithSettings>);
}

function CategoriesInner({ scope, startDay, onOpen }: { scope: FinanceScope; startDay: number; onOpen: Parameters<typeof CategoriesView>[0]["onOpen"] }) {
  const [m, setM] = useUrlPeriod(startDay);
  return <CategoriesView scope={scope} period={m} onPeriod={setM} onOpen={onOpen} />;
}

export function PersonalAccounts() {
  const { session } = useSession();
  const router = useRouter();
  return <AccountsView scope={{ kind: "me", userId: session.userId }} onOpen={(f) => router.push(transactionsHref(f))} />;
}
