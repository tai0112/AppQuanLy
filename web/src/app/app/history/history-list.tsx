"use client";

import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { PageHeader } from "@/components/shell/shell";
import { useSession } from "@/components/providers";
import { ErrorState, LoadingBlock, Pagination } from "@/components/ui/states";
import { bff } from "@/lib/bff";
import { formatDateTime } from "@/lib/format";
import { ACTION_LABEL, RESULT_LABEL } from "@/features/admin/labels";
import { IconBadge, Panel } from "@/features/finance/visual";

interface Row {
  id: string;
  createdAt: string;
  actorName: string;
  action: string;
  targetId?: string | null;
  reason?: string | null;
  result?: string;
}

/**
 * Lịch sử truy cập CÁ NHÂN (mẫu V4 "Truy cập dữ liệu"): quản trị viên nào đã xem / sửa dữ liệu của tôi, khi nào, vì sao.
 * Khác "Nhật ký truy cập dữ liệu" của quản trị (toàn hệ thống, có trước / sau) — trang này chỉ đọc /me/data-audits của chính mình.
 */
export default function HistoryList() {
  const { session } = useSession();
  const [page, setPage] = useState(1);
  const q = useQuery({
    queryKey: ["me", session.userId, "data-audits", page],
    queryFn: ({ signal }) => bff<{ items: Row[]; page: number; pageSize: number; totalCount: number }>("/me/data-audits", { query: { page, pageSize: 30 }, signal }),
  });
  return (
    <>
      <PageHeader title="Lịch sử truy cập" subtitle="Các lần quản trị viên xem hoặc sửa dữ liệu của bạn" />
      <Panel title="Truy cập dữ liệu" sub="Mỗi lượt quản trị viên mở / xem / sửa dữ liệu tài chính của bạn, kèm mục đích họ đã nhập.">
        <div className="mt-2" data-testid="access-history">
          {q.isPending ? (
            <LoadingBlock />
          ) : q.isError ? (
            <ErrorState error={q.error} onRetry={() => q.refetch()} />
          ) : q.data.items.length === 0 ? (
            <p className="v4-empty">Chưa có lượt truy cập nào.</p>
          ) : (
            <>
              <ul>
                {q.data.items.map((r) => (
                  <li key={r.id} className="v4-item" data-testid="access-row">
                    <IconBadge icon="clock" color={r.result && r.result !== "ok" ? "var(--expense)" : "var(--brand-600)"} />
                    <span className="min-w-0 flex-1 [overflow-wrap:anywhere]">
                      <b>{r.actorName}</b> · {ACTION_LABEL[r.action] ?? r.action}
                      <small>
                        {r.reason ? `Mục đích: ${r.reason}` : "Không ghi mục đích"}
                        {r.result && r.result !== "ok" ? ` · ${RESULT_LABEL[r.result] ?? r.result}` : ""}
                      </small>
                    </span>
                    <span className="shrink-0 text-right text-[13px] text-muted">{formatDateTime(r.createdAt)}</span>
                  </li>
                ))}
              </ul>
              <Pagination page={q.data.page} pageSize={q.data.pageSize} total={q.data.totalCount} onPage={setPage} />
            </>
          )}
        </div>
      </Panel>
    </>
  );
}
