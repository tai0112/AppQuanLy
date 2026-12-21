"use client";

import { useQuery } from "@tanstack/react-query";
import { bff } from "@/lib/bff";
import { userTimeZone } from "@/lib/format";
import { periodOf } from "@/lib/period";
import type { TxnFilters } from "@/lib/txn-filters";
import { basePath, scopeKey } from "./api";
import type { FinanceScope } from "./types";

// ---------------------------------------------------------------- Hợp đồng API Kế hoạch (xem server PlanDtos.cs)

export interface PlanRef {
  id: string;
  name: string;
  parentId?: string | null;
  icon?: string | null;
  color?: string | null;
  currencyCode?: string | null;
  isArchived: boolean;
}

/** Phạm vi định mức: 1 tổng, 2 danh mục chi, 3 nguồn tiền. Chu kỳ: 1 ngày, 2 tuần (thứ Hai), 3 kỳ tài chính, 4 năm dương lịch. */
export interface BudgetUsage {
  id: string;
  name: string;
  scope: 1 | 2 | 3;
  refId?: string | null;
  refName?: string | null;
  refColor?: string | null;
  refIcon?: string | null;
  period: 1 | 2 | 3 | 4;
  currencyCode: string;
  limit: string;
  spent: string;
  remaining: string;
  /** Đã chi / hạn mức × 100 (null khi hạn mức ≤ 0). */
  ratio: number | null;
  /** Đạt / vượt hạn mức (≥ 100%, như ứng dụng). */
  over: boolean;
  warning: boolean;
  warnPercent: number;
  isActive: boolean;
  from: string;
  toExclusive: string;
  /** Ngày địa phương "YYYY-MM-DD" (gồm hai đầu). */
  firstDay: string;
  lastDay: string;
  periodKey?: string | null;
  count: number;
  missingCount: number;
  missingPairs: string[];
  version: string;
  revision: number;
}

export interface Unbudgeted {
  categoryId?: string | null;
  name: string;
  color?: string | null;
  icon?: string | null;
  spent: string;
  count: number;
}

export interface BudgetHeadline {
  kind: "total" | "categories";
  limit: string;
  spent: string;
  remaining: string;
  over: boolean;
  budgetCount: number;
}

export interface TopExpense {
  id: string;
  amount: string;
  currencyCode: string;
  amountInBase: string;
  accountId: string;
  accountName?: string | null;
  categoryId?: string | null;
  categoryName?: string | null;
  occurredAt: string;
  note?: string | null;
}

export interface BudgetOverview {
  at: string;
  periodKey: string;
  from: string;
  toExclusive: string;
  baseCurrency: string;
  monthStartDay: number;
  budgets: BudgetUsage[];
  unbudgeted: Unbudgeted[];
  headline?: BudgetHeadline | null;
  topExpenses: TopExpense[];
  missingRateCurrencies: string[];
  categories: PlanRef[];
  accounts: PlanRef[];
  computedAt: string;
}

export interface Jar {
  id: string;
  name: string;
  icon?: string | null;
  color?: string | null;
  currencyCode: string;
  target: string;
  balance: string;
  ratio: number | null;
  deadline?: string | null;
  isClosed: boolean;
  completedAt?: string | null;
  note?: string | null;
  moveCount: number;
  lastMoveAt?: string | null;
  version: string;
  revision: number;
  createdAt: string;
}

export interface JarList {
  baseCurrency: string;
  jars: Jar[];
  accounts: PlanRef[];
  computedAt: string;
}

export interface JarMove {
  id: string;
  /** Dương = nạp, âm = rút. */
  amount: string;
  accountId?: string | null;
  accountName?: string | null;
  note?: string | null;
  occurredAt: string;
  linked: boolean;
  running: string;
}

export interface JarLedger {
  jar: Jar;
  moves: JarMove[];
}

// ---------------------------------------------------------------- Quy tắc thuần (có kiểm thử đơn vị)

/**
 * Mốc tính định mức cho kỳ đang xem: kỳ hiện tại → bây giờ (định mức ngày / tuần tính đúng hôm nay như app); kỳ đã qua → ngày cuối kỳ;
 * kỳ tương lai → đầu kỳ. Định mức theo tháng luôn rơi đúng vào kỳ đang xem.
 */
export function budgetAt(m: string, startDay: number, now = new Date()): Date {
  const p = periodOf(m, startDay);
  if (now >= p.from && now < p.toExclusive) return now;
  if (now >= p.toExclusive) return new Date(p.toExclusive.getTime() - 1);
  return p.from;
}

/** Danh sách khoản chi tính vào một định mức: đúng khoảng của định mức (kỳ "YYYY-MM" hoặc khoảng ngày), loại Chi, đúng danh mục / nguồn. */
export function budgetFilter(b: Pick<BudgetUsage, "scope" | "refId" | "periodKey" | "firstDay" | "lastDay">): TxnFilters {
  const period: TxnFilters["period"] = b.periodKey ? { kind: "month", key: b.periodKey } : { kind: "range", from: b.firstDay, to: b.lastDay };
  return {
    period,
    type: 1,
    categoryId: b.scope === 2 && b.refId ? b.refId : undefined,
    accountId: b.scope === 3 && b.refId ? b.refId : undefined,
    // Danh sách hiển thị tổng theo quy tắc hạn mức (khoản thiếu tỷ giá không cộng, gắn nhãn riêng)
    budget: true,
  };
}

/**
 * Đã vượt hạn mức: hạn mức > 0 và đã chi ≥ hạn mức — khớp ứng dụng (budgets.dart `pct >= 1` → "Vượt …", logic.dart `pct >= 100` → "Đã vượt")
 * và máy chủ (FinanceQueryService.IsOver). Hạn mức ≤ 0 / chưa có → không bao giờ "vượt".
 */
export function isOverBudget(spent: number, limit: number | null | undefined): boolean {
  return limit != null && limit > 0 && spent >= limit;
}

export const PERIOD_LABEL: Record<number, string> = { 1: "Mỗi ngày", 2: "Mỗi tuần", 3: "Mỗi tháng", 4: "Mỗi năm" };
export const SCOPE_LABEL: Record<number, string> = { 1: "Tổng chi", 2: "Danh mục", 3: "Nguồn tiền" };

/** Tên hiển thị của định mức: tên đặt + đối tượng áp dụng nếu khác tên. */
export function budgetTitle(b: Pick<BudgetUsage, "name" | "scope" | "refName">) {
  if (b.scope === 1 || !b.refName || b.refName === b.name) return b.name;
  return `${b.name} · ${b.refName}`;
}

/** Thứ tự hiển thị: vượt trước, rồi tỷ lệ giảm dần. */
export function sortBudgets(list: BudgetUsage[]): BudgetUsage[] {
  return [...list].sort((a, b) => Number(b.over) - Number(a.over) || (b.ratio ?? -1) - (a.ratio ?? -1) || a.name.localeCompare(b.name, "vi"));
}

// ---------------------------------------------------------------- Đọc

const access = (s: FinanceScope) => (s.kind === "admin" ? s.accessId : null);

export function useBudgets(scope: FinanceScope, at: Date, enabled = true) {
  // Khoá theo phút: tránh gọi lại mỗi lần render khi "bây giờ" đổi từng mili giây
  const minute = new Date(Math.floor(at.getTime() / 60_000) * 60_000);
  return useQuery({
    queryKey: [...scopeKey(scope), "budgets", minute.toISOString()],
    queryFn: ({ signal }) => bff<BudgetOverview>(`${basePath(scope)}/finance/budgets`, { query: { at: at.toISOString(), tz: userTimeZone() }, accessId: access(scope), signal }),
    enabled,
    refetchInterval: 120_000,
  });
}

export function useJars(scope: FinanceScope, enabled = true) {
  return useQuery({
    queryKey: [...scopeKey(scope), "jars"],
    queryFn: ({ signal }) => bff<JarList>(`${basePath(scope)}/jars`, { accessId: access(scope), signal }),
    enabled,
    refetchInterval: 120_000,
  });
}

export function useJarLedger(scope: FinanceScope, jarId: string | null) {
  return useQuery({
    queryKey: [...scopeKey(scope), "jar-ledger", jarId],
    queryFn: ({ signal }) => bff<JarLedger>(`${basePath(scope)}/jars/${jarId}/ledger`, { accessId: access(scope), signal }),
    enabled: !!jarId,
  });
}

// ---------------------------------------------------------------- Ghi (chỉ cá nhân — không có đường ghi quản trị)

export interface BudgetInput {
  name: string;
  scope: number;
  refId: string | null;
  period: number;
  limitAmount: string;
  warnPercent: number;
}

export const createBudget = (id: string, v: BudgetInput) => bff<BudgetUsage>("/me/budgets", { method: "POST", body: { id, ...v } });
export const updateBudget = (id: string, version: string, v: BudgetInput & { isActive: boolean }) => bff<BudgetUsage>(`/me/budgets/${id}`, { method: "PATCH", body: { version, ...v } });

export interface JarInput {
  name: string;
  targetAmount: string;
  deadline: string | null;
  note: string | null;
}

export const createJar = (id: string, v: JarInput & { currencyCode?: string }) => bff<Jar>("/me/jars", { method: "POST", body: { id, ...v } });
export const updateJar = (id: string, version: string, v: JarInput & { isClosed: boolean; color?: string | null; icon?: string | null }) =>
  bff<Jar>(`/me/jars/${id}`, { method: "PATCH", body: { version, ...v } });

/** Nạp / rút: Id do form cấp MỘT lần (gửi lại không tạo trùng). */
export const moveJar = (jarId: string, v: { id: string; kind: "deposit" | "withdraw"; amount: string; accountId: string; note: string | null }) =>
  bff<{ jar: Jar; move: JarMove }>(`/me/jars/${jarId}/moves`, { method: "POST", body: v });
