"use client";

import { useQuery } from "@tanstack/react-query";
import { bff, bffBlob } from "@/lib/bff";
import { userTimeZone } from "@/lib/format";
import type { CurrencyInfo } from "@/lib/format";
import type { Breakdown, FinanceScope, FinanceSettings, Lookups, Summary, Trends, Txn, TxnImage, TxnPage } from "./types";

export const basePath = (s: FinanceScope) => (s.kind === "me" ? "/me" : `/admin/data/users/${s.ownerId}`);
const access = (s: FinanceScope) => (s.kind === "admin" ? s.accessId : null);
/** Khoá cache tách theo tài khoản đăng nhập / chủ dữ liệu + phiên truy cập. */
export const scopeKey = (s: FinanceScope) => (s.kind === "me" ? ["me", s.userId] : ["admin", s.ownerId, s.accessId]);

export function useLookups(scope: FinanceScope) {
  return useQuery({
    queryKey: [...scopeKey(scope), "lookups"],
    queryFn: ({ signal }) => bff<Lookups>(`${basePath(scope)}/finance/lookups`, { accessId: access(scope), signal }),
    staleTime: 60_000,
  });
}

/** Dữ liệu tối thiểu cho màn Kế hoạch: ngày bắt đầu kỳ + tiền tệ (không cần quyền Giao dịch). */
export interface PlanLookups {
  settings: FinanceSettings;
  currencies: CurrencyInfo[];
}

/**
 * Cá nhân: /me/finance/budgets/lookups (quyền Định mức) hoặc /me/jars/lookups (quyền Hũ) — KHÔNG gọi /me/finance/lookups (cần quyền Giao dịch).
 * Quản trị: lookups của chủ dữ liệu qua phiên (trang quản trị luôn cần quyền xem dữ liệu).
 */
export function usePlanLookups(scope: FinanceScope, kind: "budgets" | "jars") {
  return useQuery({
    queryKey: [...scopeKey(scope), "plan-lookups", scope.kind === "me" ? kind : "admin"],
    queryFn: async ({ signal }): Promise<PlanLookups> => {
      if (scope.kind === "me") return bff<PlanLookups>(kind === "budgets" ? "/me/finance/budgets/lookups" : "/me/jars/lookups", { signal });
      const l = await bff<Lookups>(`${basePath(scope)}/finance/lookups`, { accessId: scope.accessId, signal });
      return { settings: l.settings, currencies: l.currencies };
    },
    staleTime: 60_000,
  });
}

/** Cờ tính năng web của máy chủ (ghi cá nhân). Lỗi / chưa tải → coi như bật (máy chủ vẫn kiểm tra lại mỗi lần ghi). */
export function useWebFeatures(userId: string) {
  return useQuery({
    queryKey: ["me", userId, "web-features"],
    queryFn: ({ signal }) => bff<{ personalWriteEnabled: boolean }>("/me/web-features", { signal }),
    staleTime: 60_000,
  });
}

/** Quản trị: tab nào của người đang xem có dữ liệu (null = không có quyền xem phần đó). */
export interface DataAvailability {
  transactionCount: number;
  budgetCount: number | null;
  jarCount: number | null;
}

export function useAvailability(scope: FinanceScope) {
  return useQuery({
    queryKey: [...scopeKey(scope), "availability"],
    queryFn: ({ signal }) => bff<DataAvailability>(`${basePath(scope)}/finance/availability`, { accessId: access(scope), signal }),
    enabled: scope.kind === "admin",
    staleTime: 60_000,
  });
}

export function useSummary(scope: FinanceScope, from: Date, to: Date, enabled = true) {
  return useQuery({
    queryKey: [...scopeKey(scope), "summary", from.toISOString(), to.toISOString()],
    queryFn: ({ signal }) =>
      bff<Summary>(`${basePath(scope)}/finance/summary`, { query: { from: from.toISOString(), toExclusive: to.toISOString(), tz: userTimeZone() }, accessId: access(scope), signal }),
    enabled,
    refetchInterval: 120_000, // làm mới có giới hạn (dữ liệu có thể đổi từ app)
  });
}

/** Phân tích kỳ: chi theo tuần (đoạn 7 ngày từ đầu kỳ) + theo nguồn tiền, tổng hợp trên máy chủ. */
export function useBreakdown(scope: FinanceScope, from: Date, to: Date, enabled = true) {
  return useQuery({
    queryKey: [...scopeKey(scope), "breakdown", from.toISOString(), to.toISOString()],
    queryFn: ({ signal }) =>
      bff<Breakdown>(`${basePath(scope)}/finance/breakdown`, { query: { from: from.toISOString(), toExclusive: to.toISOString(), tz: userTimeZone() }, accessId: access(scope), signal }),
    enabled,
    refetchInterval: 120_000,
  });
}

/** Thu / chi nhiều kỳ (biểu đồ cột), kỳ cuối = end ("YYYY-MM"). */
export function useTrends(scope: FinanceScope, end: string, count = 6, enabled = true) {
  return useQuery({
    queryKey: [...scopeKey(scope), "trends", end, count],
    queryFn: ({ signal }) => bff<Trends>(`${basePath(scope)}/finance/trends`, { query: { end, count, tz: userTimeZone() }, accessId: access(scope), signal }),
    enabled,
    refetchInterval: 120_000,
  });
}

/** Số dư từng nguồn (cá nhân: quyền Tài khoản; quản trị: quyền xem dữ liệu, phiên truy cập). */
export function useAccounts(scope: FinanceScope, enabled = true) {
  return useQuery({
    queryKey: [...scopeKey(scope), "accounts"],
    queryFn: ({ signal }) => {
      if (scope.kind === "me") return bff<Summary>("/me/finance/accounts", { query: { tz: userTimeZone() }, signal });
      const now = new Date();
      return bff<Summary>(`${basePath(scope)}/finance/summary`, {
        query: { from: new Date(now.getTime() - 86_400_000).toISOString(), toExclusive: now.toISOString(), tz: userTimeZone() },
        accessId: scope.accessId,
        signal,
      });
    },
    enabled,
  });
}

export interface TxnFilter {
  from?: Date;
  to?: Date;
  allTime?: boolean;
  type?: number;
  accountId?: string;
  categoryId?: string;
  categoryGroup?: string;
  hasImages?: boolean;
  /** Bỏ chuyển khoản nội bộ (danh sách "mọi khoản thu và chi"). */
  excludeTransfers?: boolean;
  q?: string;
  page: number;
  pageSize: number;
}

export function useTransactions(scope: FinanceScope, f: TxnFilter, enabled = true) {
  return useQuery({
    queryKey: [...scopeKey(scope), "transactions", f.allTime ? "all" : `${f.from?.toISOString()}|${f.to?.toISOString()}`, f.type, f.accountId, f.categoryId, f.categoryGroup, f.hasImages, f.excludeTransfers, f.q, f.page, f.pageSize],
    queryFn: ({ signal }) =>
      bff<TxnPage>(`${basePath(scope)}/transactions`, {
        query: {
          allTime: f.allTime ? "true" : undefined,
          from: f.allTime ? undefined : f.from?.toISOString(),
          toExclusive: f.allTime ? undefined : f.to?.toISOString(),
          type: f.type,
          accountId: f.accountId,
          categoryId: f.categoryId,
          categoryGroup: f.categoryGroup,
          hasImages: f.hasImages ? "true" : undefined,
          excludeTransfers: f.excludeTransfers ? "true" : undefined,
          q: f.q,
          page: f.page,
          pageSize: f.pageSize,
          tz: userTimeZone(),
        },
        accessId: access(scope),
        signal,
      }),
    enabled,
    placeholderData: (prev) => prev,
    refetchInterval: 120_000,
  });
}

/** Một trang giao dịch theo bộ lọc (dùng cho xuất CSV toàn bộ trang; không cache). */
export const fetchTransactionsPage = (scope: FinanceScope, f: TxnFilter, signal?: AbortSignal) =>
  bff<TxnPage>(`${basePath(scope)}/transactions`, {
    query: {
      allTime: f.allTime ? "true" : undefined,
      from: f.allTime ? undefined : f.from?.toISOString(),
      toExclusive: f.allTime ? undefined : f.to?.toISOString(),
      type: f.type,
      accountId: f.accountId,
      categoryId: f.categoryId,
      categoryGroup: f.categoryGroup,
      hasImages: f.hasImages ? "true" : undefined,
      excludeTransfers: f.excludeTransfers ? "true" : undefined,
      q: f.q,
      page: f.page,
      pageSize: f.pageSize,
      tz: userTimeZone(),
    },
    accessId: access(scope),
    signal,
  });

export const getTransaction = (scope: FinanceScope, id: string) => bff<Txn>(`${basePath(scope)}/transactions/${id}`, { accessId: access(scope) });

/** Có được xem ảnh trong phạm vi này không (cá nhân: luôn; quản trị: quyền xem ảnh riêng). */
export const canViewImages = (s: FinanceScope) => s.kind === "me" || s.canViewImages;

export function useTxnImages(scope: FinanceScope, txnId: string | null, enabled = true) {
  return useQuery({
    queryKey: [...scopeKey(scope), "images", txnId],
    queryFn: ({ signal }) => bff<TxnImage[]>(`${basePath(scope)}/transactions/${txnId}/images`, { accessId: access(scope), signal }),
    enabled: enabled && !!txnId && canViewImages(scope),
    staleTime: 30_000,
  });
}

/** Nội dung một ảnh (Blob). KHÔNG cache qua React Query: người gọi tạo / thu hồi object URL theo vòng đời hiển thị. */
export const fetchTxnImage = (scope: FinanceScope, txnId: string, imageId: string, signal?: AbortSignal) =>
  bffBlob(`${basePath(scope)}/transactions/${txnId}/images/${imageId}`, { accessId: access(scope), signal });

export interface TxnInput {
  type: number;
  amount: string;
  accountId: string;
  categoryId: string;
  occurredAt: string;
  note: string | null;
}

export const createTransaction = (scope: FinanceScope, id: string, v: TxnInput, reason?: string) =>
  bff<Txn>(`${basePath(scope)}/transactions`, { method: "POST", body: { id, ...v, ...(scope.kind === "admin" ? { reason } : {}) }, accessId: access(scope) });

export const updateTransaction = (scope: FinanceScope, id: string, version: string, v: TxnInput, reason?: string) =>
  bff<Txn>(`${basePath(scope)}/transactions/${id}`, { method: "PATCH", body: { version, ...v, ...(scope.kind === "admin" ? { reason } : {}) }, accessId: access(scope) });

/** Xoá mềm. Quản trị viên: version + lý do trong body (không đưa lý do lên URL). */
export const deleteTransaction = (scope: FinanceScope, id: string, version: string, reason?: string) =>
  scope.kind === "admin"
    ? bff<boolean>(`${basePath(scope)}/transactions/${id}`, { method: "DELETE", body: { version, reason }, accessId: scope.accessId })
    : bff<boolean>(`${basePath(scope)}/transactions/${id}`, { method: "DELETE", query: { version } });

/** UUID v7 cho giao dịch mới (ổn định qua các lần gửi lại → máy chủ không tạo trùng). */
export function uuidv7(): string {
  const b = new Uint8Array(16);
  crypto.getRandomValues(b);
  const ts = BigInt(Date.now());
  for (let i = 0; i < 6; i++) b[i] = Number((ts >> BigInt(8 * (5 - i))) & 0xffn);
  b[6] = (b[6]! & 0x0f) | 0x70;
  b[8] = (b[8]! & 0x3f) | 0x80;
  const h = [...b].map((x) => x.toString(16).padStart(2, "0")).join("");
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20)}`;
}
