"use client";

import { useQuery } from "@tanstack/react-query";
import { bff } from "@/lib/bff";
import { userTimeZone } from "@/lib/format";
import type { FinanceScope, Lookups, Summary, Txn, TxnPage } from "./types";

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

export function useSummary(scope: FinanceScope, from: Date, to: Date, enabled = true) {
  return useQuery({
    queryKey: [...scopeKey(scope), "summary", from.toISOString(), to.toISOString()],
    queryFn: ({ signal }) =>
      bff<Summary>(`${basePath(scope)}/finance/summary`, { query: { from: from.toISOString(), toExclusive: to.toISOString(), tz: userTimeZone() }, accessId: access(scope), signal }),
    enabled,
    refetchInterval: 120_000, // làm mới có giới hạn (dữ liệu có thể đổi từ app)
  });
}

export interface TxnFilter {
  from?: Date;
  to?: Date;
  type?: number;
  accountId?: string;
  categoryId?: string;
  q?: string;
  page: number;
  pageSize: number;
}

export function useTransactions(scope: FinanceScope, f: TxnFilter, enabled = true) {
  return useQuery({
    queryKey: [...scopeKey(scope), "transactions", f.from?.toISOString(), f.to?.toISOString(), f.type, f.accountId, f.categoryId, f.q, f.page, f.pageSize],
    queryFn: ({ signal }) =>
      bff<TxnPage>(`${basePath(scope)}/transactions`, {
        query: {
          from: f.from?.toISOString(),
          toExclusive: f.to?.toISOString(),
          type: f.type,
          accountId: f.accountId,
          categoryId: f.categoryId,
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

export const getTransaction = (scope: FinanceScope, id: string) => bff<Txn>(`${basePath(scope)}/transactions/${id}`, { accessId: access(scope) });

export interface TxnInput {
  type: number;
  amount: string;
  accountId: string;
  categoryId: string;
  occurredAt: string;
  note: string | null;
}

export const createTransaction = (scope: FinanceScope, id: string, v: TxnInput) => bff<Txn>(`${basePath(scope)}/transactions`, { method: "POST", body: { id, ...v } });

export const updateTransaction = (scope: FinanceScope, id: string, version: string, v: TxnInput, reason?: string) =>
  bff<Txn>(`${basePath(scope)}/transactions/${id}`, { method: "PATCH", body: { version, ...v, ...(scope.kind === "admin" ? { reason } : {}) }, accessId: access(scope) });

export const deleteTransaction = (scope: FinanceScope, id: string, version: string) => bff<boolean>(`${basePath(scope)}/transactions/${id}`, { method: "DELETE", query: { version } });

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
