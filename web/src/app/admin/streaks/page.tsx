"use client";

import { useState } from "react";
import { useDebounced, usePageFor } from "@/lib/hooks";
import { useQuery } from "@tanstack/react-query";
import { PageHeader } from "@/components/shell/shell";
import { useSession } from "@/components/providers";
import { Drawer } from "@/components/ui/drawer";
import { Input } from "@/components/ui/field";
import { Card, EmptyState, ErrorState, LoadingBlock, Pagination } from "@/components/ui/states";
import { bff, BffError } from "@/lib/bff";
import { formatDateTime } from "@/lib/format";

interface Row {
  userId: string;
  displayName: string;
  username?: string | null;
  currentDays: number;
  longestDays: number;
  lastPostDay?: string | null;
  recoveriesUsedThisMonth: number;
  computedAt?: string | null;
}
interface Detail {
  row: Row;
  audits: { id: string; actorName?: string | null; action: string; reason?: string | null; createdAt: string }[];
}

/** Chuỗi đăng bài: chỉ số liệu (không đọc nội dung bài). Tính lại / backfill để đợt sau (cần lý do + phạm vi). */
export default function StreaksPage() {
  const { can } = useSession();
  const [q, setQ] = useState("");
  const dq = useDebounced(q.trim());
  const [page, setPage] = usePageFor(dq);
  const [open, setOpen] = useState<string | null>(null);
  const list = useQuery({
    queryKey: ["admin-streaks", dq, page],
    queryFn: ({ signal }) => bff<{ items: Row[]; page: number; pageSize: number; totalCount: number }>("/admin/streaks", { query: { q: dq, page, pageSize: 30 }, signal }),
    enabled: can("QUAN_TRI.CHUOI_DANG_BAI"),
    placeholderData: (p) => p,
  });
  const detail = useQuery({ queryKey: ["admin-streak", open], queryFn: ({ signal }) => bff<Detail>(`/admin/streaks/${open}`, { signal }), enabled: !!open });
  if (!can("QUAN_TRI.CHUOI_DANG_BAI")) return <ErrorState error={new BffError(403, "FORBIDDEN", "Cần quyền Chuỗi đăng bài")} />;
  return (
    <>
      <PageHeader title="Chuỗi đăng bài" subtitle="Chỉ số liệu chuỗi, không hiển thị nội dung bài viết" />
      <Input className="mb-4 max-w-sm" placeholder="Tìm người dùng…" value={q} onChange={(e) => setQ(e.target.value)} aria-label="Tìm người dùng" />
      <Card className="p-0 sm:p-0">
        {list.isPending ? (
          <div className="p-4">
            <LoadingBlock />
          </div>
        ) : list.isError ? (
          <div className="p-4">
            <ErrorState error={list.error} onRetry={() => list.refetch()} />
          </div>
        ) : list.data.items.length === 0 ? (
          <div className="p-4">
            <EmptyState title="Không có dữ liệu" />
          </div>
        ) : (
          <>
            <table className="w-full text-sm">
              <thead className="surface-2 text-left">
                <tr>
                  <th className="px-4 py-2 font-medium">Người dùng</th>
                  <th className="px-4 py-2 text-right font-medium">Hiện tại</th>
                  <th className="hidden px-4 py-2 text-right font-medium sm:table-cell">Dài nhất</th>
                  <th className="hidden px-4 py-2 font-medium sm:table-cell">Ngày đăng cuối</th>
                </tr>
              </thead>
              <tbody>
                {list.data.items.map((r) => (
                  <tr key={r.userId} className="cursor-pointer border-t border-soft hover:bg-black/[0.02]" onClick={() => setOpen(r.userId)}>
                    <td className="px-4 py-2">
                      <button className="text-left" onClick={() => setOpen(r.userId)}>
                        {r.displayName} <span className="text-muted">@{r.username}</span>
                      </button>
                    </td>
                    <td className="px-4 py-2 text-right tabular-nums">{r.currentDays}</td>
                    <td className="hidden px-4 py-2 text-right tabular-nums sm:table-cell">{r.longestDays}</td>
                    <td className="hidden px-4 py-2 sm:table-cell">{r.lastPostDay ?? "—"}</td>
                  </tr>
                ))}
              </tbody>
            </table>
            <div className="px-4 pb-3">
              <Pagination page={list.data.page} pageSize={list.data.pageSize} total={list.data.totalCount} onPage={setPage} />
            </div>
          </>
        )}
      </Card>
      <Drawer open={!!open} onClose={() => setOpen(null)} title="Chi tiết chuỗi">
        {detail.isPending ? (
          <LoadingBlock />
        ) : detail.isError ? (
          <ErrorState error={detail.error} />
        ) : (
          <div className="flex flex-col gap-3 text-sm">
            <p className="font-medium">{detail.data.row.displayName}</p>
            <p>
              Hiện tại {detail.data.row.currentDays} ngày · dài nhất {detail.data.row.longestDays} · khôi phục tháng này {detail.data.row.recoveriesUsedThisMonth}
            </p>
            <p className="text-muted">Tính lúc {detail.data.row.computedAt ? formatDateTime(detail.data.row.computedAt) : "—"}</p>
            <h3 className="font-semibold">Lịch sử quản trị</h3>
            {detail.data.audits.length === 0 ? (
              <p className="text-muted">Chưa có</p>
            ) : (
              <ul className="flex flex-col gap-1">
                {detail.data.audits.map((a) => (
                  <li key={a.id}>
                    {formatDateTime(a.createdAt)} · {a.actorName} · {a.action} {a.reason && `· ${a.reason}`}
                  </li>
                ))}
              </ul>
            )}
          </div>
        )}
      </Drawer>
    </>
  );
}
