"use client";

import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { bff } from "@/lib/bff";
import { formatDateTime } from "@/lib/format";
import { Badge, EmptyState, ErrorState, LoadingBlock, Pagination } from "@/components/ui/states";
import { ACTION_LABEL, RESULT_LABEL } from "./labels";
import type { DataAudit, Paged } from "./types";

/** Nhật ký truy cập dữ liệu (quyền QUAN_TRI.DU_LIEU_NHAT_KY). Trước / sau chỉ gồm trường giới hạn; ghi chú đã che. */
export function AuditsList({ ownerId }: { ownerId?: string }) {
  const [page, setPage] = useState(1);
  const [open, setOpen] = useState<string | null>(null);
  const q = useQuery({
    queryKey: ["data-audits", ownerId ?? "all", page],
    queryFn: ({ signal }) => bff<Paged<DataAudit>>("/admin/data/audits", { query: { ownerId, page, pageSize: 30 }, signal }),
  });
  if (q.isPending) return <LoadingBlock rows={6} />;
  if (q.isError) return <ErrorState error={q.error} onRetry={() => q.refetch()} />;
  if (q.data.items.length === 0) return <EmptyState title="Chưa có nhật ký" />;
  return (
    <div>
      <ul className="divide-y divide-[var(--border)]">
        {q.data.items.map((a) => (
          <li key={a.id} className="py-2.5 text-sm">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <p>
                <b>{a.actorName ?? a.actorUserId}</b> · {ACTION_LABEL[a.action] ?? a.action}
                {!ownerId && <> · dữ liệu của {a.ownerName ?? a.ownerUserId}</>}
              </p>
              <Badge tone={a.result === "ok" ? "green" : a.result === "denied" ? "red" : "amber"}>{RESULT_LABEL[a.result] ?? a.result}</Badge>
            </div>
            <p className="text-muted">
              {formatDateTime(a.createdAt)}
              {a.reason ? ` · ${a.reason}` : ""}
              {a.requestId ? ` · mã ${a.requestId}` : ""}
            </p>
            {(a.beforeJson || a.afterJson) && (
              <button className="text-xs text-brand-600 underline" onClick={() => setOpen(open === a.id ? null : a.id)} aria-expanded={open === a.id}>
                {open === a.id ? "Ẩn trước / sau" : "Xem trước / sau"}
              </button>
            )}
            {open === a.id && (
              <div className="anim-fade mt-2 grid gap-2 sm:grid-cols-2">
                <pre className="overflow-x-auto rounded-lg surface-2 p-2 text-xs">{pretty(a.beforeJson)}</pre>
                <pre className="overflow-x-auto rounded-lg surface-2 p-2 text-xs">{pretty(a.afterJson)}</pre>
              </div>
            )}
          </li>
        ))}
      </ul>
      <Pagination page={q.data.page} pageSize={q.data.pageSize} total={q.data.totalCount} onPage={setPage} />
    </div>
  );
}

function pretty(j?: string | null) {
  if (!j) return "—";
  try {
    return JSON.stringify(JSON.parse(j), null, 2);
  } catch {
    return j;
  }
}
