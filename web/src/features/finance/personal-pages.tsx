"use client";

import { Suspense, useCallback, useEffect } from "react";
import { useRouter, useSearchParams } from "next/navigation";
import { useSession } from "@/components/providers";
import { ErrorState, LoadingBlock } from "@/components/ui/states";
import { BffError } from "@/lib/bff";
import { monthPeriod, type TxnFilters } from "@/lib/txn-filters";
import { personalHome } from "@/lib/perms";
import { useLookups, usePlanLookups, useWebFeatures } from "./api";
import { OverviewView } from "./overview-view";
import { AnalysisView } from "./analysis-view";
import { TransactionsView } from "./transactions-view";
import { CategoriesView } from "./categories-view";
import { AccountsView } from "./accounts-view";
import { BudgetsView, useAnalysisBudgets } from "./budgets-view";
import { JarsView } from "./jars-view";
import { rememberBack, takeBack, useBackEntry } from "./back-nav";
import { transactionsHref, useUrlFilters, useUrlPeriod } from "./url-state";
import type { FinanceScope } from "./types";

/** Các màn tài chính cá nhân: trạng thái (kỳ, bộ lọc) nằm trên URL → nút Quay lại giữ đúng ngữ cảnh. */
/** Phạm vi cá nhân: chỉ đọc khi máy chủ tắt ghi trên web (WebData:PersonalWriteEnabled). Chưa tải / lỗi → không chặn (API vẫn kiểm tra). */
function usePersonalScope(): FinanceScope {
  const { session } = useSession();
  const features = useWebFeatures(session.userId);
  return { kind: "me", userId: session.userId, readOnly: features.data?.personalWriteEnabled === false };
}

function WithSettings({ children }: { children: (scope: FinanceScope, startDay: number) => React.ReactNode }) {
  const scope = usePersonalScope();
  const lookups = useLookups(scope);
  if (lookups.isPending) return <LoadingBlock rows={6} />;
  if (lookups.isError) return <ErrorState error={lookups.error} onRetry={() => lookups.refetch()} />;
  return <>{children(scope, lookups.data.settings.monthStartDay)}</>;
}

/** Như WithSettings cho màn Kế hoạch: ngày bắt đầu kỳ theo quyền Định mức / Hũ — KHÔNG cần quyền Giao dịch. */
function WithPlanSettings({ kind, children }: { kind: "budgets" | "jars"; children: (scope: FinanceScope, startDay: number) => React.ReactNode }) {
  const scope = usePersonalScope();
  const lookups = usePlanLookups(scope, kind);
  if (lookups.isPending) return <LoadingBlock rows={6} />;
  if (lookups.isError) return <ErrorState error={lookups.error} onRetry={() => lookups.refetch()} />;
  return <>{children(scope, lookups.data.settings.monthStartDay)}</>;
}

const suspended = (node: React.ReactNode) => <Suspense fallback={<LoadingBlock rows={6} />}>{node}</Suspense>;

const PAGE_LABEL: Record<string, string> = {
  "/app": "Tổng quan",
  "/app/analysis": "Phân tích",
  "/app/accounts": "Tài khoản",
  "/app/categories": "Danh mục",
  "/app/budgets": "Ngân sách",
};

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

/** Tổng quan cần quyền Giao dịch; thiếu quyền (vd. chỉ có Định mức / Hũ) → chuyển sang trang đầu được phép, không gọi API Giao dịch. */
function RedirectHome() {
  const { session } = useSession();
  const router = useRouter();
  const to = personalHome(session.codes);
  useEffect(() => {
    if (to !== "/app") router.replace(to);
  }, [router, to]);
  return to === "/app" ? null : <LoadingBlock rows={4} />;
}

export function PersonalOverview() {
  const { can, session } = useSession();
  if (!can("TAI_CHINH.GIAO_DICH")) return <RedirectHome />;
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
  const { can } = useSession();
  // Biểu đồ thứ 6 (Mức sử dụng ngân sách): chỉ khi có quyền Định mức
  const budgets = useAnalysisBudgets(scope, m, startDay, can("TAI_CHINH.DINH_MUC"));
  return (
    <AnalysisView
      scope={scope}
      period={m}
      onPeriod={setM}
      onOpen={nav.open}
      title="Phân tích"
      subtitle={name}
      onSearch={nav.search}
      onOpenCategories={() => nav.categories(m)}
      budgets={budgets}
    />
  );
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

/** Ngân sách (TAI_CHINH.DINH_MUC): kỳ trên URL → mở danh sách khoản chi của một hạn mức rồi Quay lại đúng kỳ + vị trí cuộn. */
export function PersonalBudgets() {
  const { session, can } = useSession();
  if (!can("TAI_CHINH.DINH_MUC")) return <ErrorState error={new BffError(403, "FORBIDDEN", "Chức năng Định mức chưa được cấp")} />;
  return suspended(<WithPlanSettings kind="budgets">{(scope, startDay) => <BudgetsInner scope={scope} startDay={startDay} name={session.displayName} />}</WithPlanSettings>);
}

function BudgetsInner({ scope, startDay, name }: { scope: FinanceScope; startDay: number; name: string }) {
  const [m, setM] = useUrlPeriod(startDay);
  const nav = useNav();
  const { can } = useSession();
  // Danh sách khoản chi chỉ khi có quyền Giao dịch (không suy ra quyền xem giao dịch từ quyền Định mức)
  return <BudgetsView scope={scope} period={m} onPeriod={setM} onOpen={can("TAI_CHINH.GIAO_DICH") ? nav.open : undefined} title="Ngân sách" subtitle={name} />;
}

/** Hũ tiết kiệm (TAI_CHINH.HU_TIET_KIEM). */
export function PersonalJars() {
  const { session, can } = useSession();
  if (!can("TAI_CHINH.HU_TIET_KIEM")) return <ErrorState error={new BffError(403, "FORBIDDEN", "Chức năng Hũ tiết kiệm chưa được cấp")} />;
  return <JarsInner name={session.displayName} />;
}

function JarsInner({ name }: { name: string }) {
  const scope = usePersonalScope();
  return <JarsView scope={scope} title="Hũ tiết kiệm" subtitle={name} />;
}
