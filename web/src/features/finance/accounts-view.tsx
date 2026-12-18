"use client";

import { Badge, Card, EmptyState, ErrorState, LoadingBlock } from "@/components/ui/states";
import type { TxnFilters } from "@/lib/txn-filters";
import { useAccounts, useLookups } from "./api";
import { Money } from "./money";
import type { FinanceScope } from "./types";

const ACCOUNT_TYPE: Record<number, string> = { 1: "Tiền mặt", 2: "Ngân hàng", 3: "Ví điện tử", 4: "Thẻ tín dụng", 99: "Khác" };

/**
 * Nguồn tiền kèm số dư ban đầu + hiện tại (cùng công thức với ứng dụng), tiền tệ, trạng thái lưu trữ, cờ tính vào tổng.
 * Bấm một nguồn → toàn bộ lịch sử của riêng nguồn đó (gồm cả chuyển khoản vào / ra; chuyển khoản không tính thu chi).
 */
export function AccountsView({ scope, onOpen }: { scope: FinanceScope; onOpen: (f: TxnFilters) => void }) {
  const lookups = useLookups(scope);
  const q = useAccounts(scope);
  if (q.isPending || lookups.isPending) return <LoadingBlock rows={5} />;
  if (q.isError) return <ErrorState error={q.error} onRetry={() => q.refetch()} />;
  const accounts = q.data.accounts ?? [];
  const currencies = lookups.data?.currencies;
  const base = q.data.baseCurrency;
  return (
    <div className="flex flex-col gap-4">
      <section className="anim-in rounded-2xl bg-[var(--balance)] p-5 text-white shadow-sm">
        <p className="text-sm text-white/85">Tổng số dư hiện tại</p>
        <Money value={q.data.totalBalance} code={base} currencies={currencies} className="block whitespace-normal text-left text-2xl font-semibold [overflow-wrap:anywhere] sm:text-3xl" />
        <p className="mt-1 text-xs text-white/70">Gồm các nguồn chưa lưu trữ và được tính vào tổng · quy đổi về {base}</p>
      </section>
      {q.data.missingRateCurrencies.length ? <p className="text-sm text-amber-600">Thiếu tỷ giá {q.data.missingRateCurrencies.join(", ")} → cộng theo số gốc như ứng dụng.</p> : null}
      {accounts.length === 0 ? (
        <EmptyState title="Chưa có nguồn tiền">Thêm nguồn tiền trên ứng dụng LinTin.</EmptyState>
      ) : (
        <Card className="p-0 sm:p-0">
          <div className="hidden grid-cols-[1fr_auto_auto] gap-4 border-b border-soft px-4 py-2.5 text-sm font-medium surface-2 sm:grid">
            <span>Nguồn tiền</span>
            <span className="w-40 text-right">Số dư ban đầu</span>
            <span className="w-44 text-right">Số dư hiện tại</span>
          </div>
          <ul className="divide-y divide-[var(--border)]">
            {accounts.map((a) => (
              <li key={a.id}>
                <button
                  type="button"
                  onClick={() => onOpen({ period: { kind: "all" }, accountId: a.id })}
                  className="grid min-h-14 w-full grid-cols-[1fr_auto] items-center gap-x-4 gap-y-1 px-4 py-3 text-left hover:bg-black/[0.02] sm:grid-cols-[1fr_auto_auto] dark:hover:bg-white/[0.03]"
                  aria-label={`Xem lịch sử nguồn ${a.name}`}
                >
                  <span className="flex min-w-0 items-center gap-3">
                    <span className="size-3 shrink-0 rounded-full" style={{ background: a.color ?? "var(--muted)" }} aria-hidden />
                    <span className="min-w-0">
                      <span className="block truncate font-medium">{a.name}</span>
                      <span className="flex flex-wrap items-center gap-1 text-xs text-muted">
                        {ACCOUNT_TYPE[a.type] ?? "Khác"} · {a.currencyCode} {a.isArchived && <Badge>Đã lưu trữ</Badge>} {!a.includeInTotal && <Badge tone="amber">Không tính vào tổng</Badge>}
                      </span>
                    </span>
                  </span>
                  <span className="text-right text-sm text-muted sm:w-40">
                    <span className="sm:hidden">Ban đầu </span>
                    <Money value={a.openingBalance} code={a.currencyCode} currencies={currencies} />
                  </span>
                  <span className="col-span-2 text-right sm:col-span-1 sm:w-44">
                    <Money value={a.balance} code={a.currencyCode} currencies={currencies} tone={a.balance.startsWith("-") ? "expense" : undefined} className="block font-semibold" />
                    {a.currencyCode !== base && a.balanceInBase && <Money value={a.balanceInBase} code={base} currencies={currencies} className="block text-xs text-muted" />}
                  </span>
                </button>
              </li>
            ))}
          </ul>
        </Card>
      )}
      <p className="text-xs text-muted">Số dư = số dư ban đầu + thu − chi ± chuyển khoản ± hũ tiết kiệm ± công nợ. Thêm / sửa nguồn tiền trên ứng dụng.</p>
    </div>
  );
}
