"use client";

import { useQuery } from "@tanstack/react-query";
import { bff } from "@/lib/bff";
import { userTimeZone } from "@/lib/format";
import { Badge, Card, EmptyState, ErrorState, LoadingBlock } from "@/components/ui/states";
import { basePath, scopeKey, useLookups } from "./api";
import { Money } from "./money";
import type { FinanceScope, Summary } from "./types";

const ACCOUNT_TYPE: Record<number, string> = { 1: "Tiền mặt", 2: "Ngân hàng", 3: "Ví điện tử", 4: "Thẻ tín dụng", 99: "Khác" };

/** Nguồn tiền kèm số dư (cùng công thức với ứng dụng). */
export function AccountsView({ scope }: { scope: FinanceScope }) {
  const lookups = useLookups(scope);
  const q = useQuery({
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
  });
  if (q.isPending || lookups.isPending) return <LoadingBlock rows={5} />;
  if (q.isError) return <ErrorState error={q.error} onRetry={() => q.refetch()} />;
  const accounts = q.data.accounts ?? [];
  const currencies = lookups.data?.currencies;
  return (
    <div className="flex flex-col gap-4">
      <Card>
        <p className="text-sm text-muted">Tổng số dư (tính vào tổng, chưa lưu trữ)</p>
        <Money value={q.data.totalBalance} code={q.data.baseCurrency} currencies={currencies} className="block text-left text-2xl font-semibold" />
      </Card>
      {accounts.length === 0 ? (
        <EmptyState title="Chưa có nguồn tiền">Thêm nguồn tiền trên ứng dụng LinTin.</EmptyState>
      ) : (
        <Card className="p-0 sm:p-0">
          <ul className="divide-y divide-[var(--border)]">
            {accounts.map((a) => (
              <li key={a.id} className="flex items-center justify-between gap-3 px-4 py-3">
                <div className="flex min-w-0 items-center gap-3">
                  <span className="size-3 shrink-0 rounded-full" style={{ background: a.color ?? "var(--muted)" }} aria-hidden />
                  <div className="min-w-0">
                    <p className="truncate font-medium">{a.name}</p>
                    <p className="text-xs text-muted">
                      {ACCOUNT_TYPE[a.type] ?? "Khác"} · {a.currencyCode} {a.isArchived && <Badge>Đã lưu trữ</Badge>} {!a.includeInTotal && <Badge tone="amber">Không tính vào tổng</Badge>}
                    </p>
                  </div>
                </div>
                <div className="text-right">
                  <Money value={a.balance} code={a.currencyCode} currencies={currencies} className="block font-semibold" />
                  {a.currencyCode !== q.data.baseCurrency && a.balanceInBase && <Money value={a.balanceInBase} code={q.data.baseCurrency} currencies={currencies} className="block text-xs text-muted" />}
                </div>
              </li>
            ))}
          </ul>
        </Card>
      )}
      <p className="text-xs text-muted">Thêm / sửa nguồn tiền thực hiện trên ứng dụng (đợt sau mới mở trên web).</p>
    </div>
  );
}
