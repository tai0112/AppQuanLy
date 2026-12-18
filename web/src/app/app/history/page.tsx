"use client";

import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { PageHeader } from "@/components/shell/shell";
import { useSession } from "@/components/providers";
import { Card, EmptyState, ErrorState, LoadingBlock, Pagination } from "@/components/ui/states";
import { bff } from "@/lib/bff";
import { formatDateTime } from "@/lib/format";
import { ACTION_LABEL } from "@/features/admin/labels";

interface Row {
  id: string;
  createdAt: string;
  actorName: string;
  action: string;
  targetId?: string | null;
  reason?: string | null;
}

/** Chủ dữ liệu xem quản trị viên nào đã xem / sửa dữ liệu của mình, khi nào, vì sao. */
export default function HistoryPage() {
  const { session } = useSession();
  const [page, setPage] = useState(1);
  const q = useQuery({
    queryKey: ["me", session.userId, "data-audits", page],
    queryFn: ({ signal }) => bff<{ items: Row[]; page: number; pageSize: number; totalCount: number }>("/me/data-audits", { query: { page, pageSize: 30 }, signal }),
  });
  return (
    <>
      <PageHeader title="Lịch sử truy cập dữ liệu" subtitle="Các lần quản trị viên xem hoặc sửa dữ liệu của bạn" />
      <Card>
        {q.isPending ? (
          <LoadingBlock />
        ) : q.isError ? (
          <ErrorState error={q.error} onRetry={() => q.refetch()} />
        ) : q.data.items.length === 0 ? (
          <EmptyState title="Chưa có lượt truy cập nào" />
        ) : (
          <>
            <ul className="divide-y divide-[var(--border)]">
              {q.data.items.map((r) => (
                <li key={r.id} className="py-2.5 text-sm">
                  <p>
                    <b>{r.actorName}</b> · {ACTION_LABEL[r.action] ?? r.action}
                  </p>
                  <p className="text-muted">
                    {formatDateTime(r.createdAt)}
                    {r.reason ? ` · Lý do: ${r.reason}` : ""}
                  </p>
                </li>
              ))}
            </ul>
            <Pagination page={q.data.page} pageSize={q.data.pageSize} total={q.data.totalCount} onPage={setPage} />
          </>
        )}
      </Card>
    </>
  );
}
