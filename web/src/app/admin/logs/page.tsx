"use client";

import { useState } from "react";
import { useDebounced, usePageFor } from "@/lib/hooks";
import { useQuery } from "@tanstack/react-query";
import { PageHeader } from "@/components/shell/shell";
import { useSession } from "@/components/providers";
import { Drawer } from "@/components/ui/drawer";
import { Input, Select } from "@/components/ui/field";
import { Badge, Card, EmptyState, ErrorState, LoadingBlock, Pagination } from "@/components/ui/states";
import { bff, BffError } from "@/lib/bff";
import { formatDateTime } from "@/lib/format";

interface Log {
  id: string;
  createdAt: string;
  userId?: string | null;
  username?: string | null;
  method: string;
  path: string;
  queryString?: string | null;
  statusCode: number;
  durationMs: number;
  ipAddress?: string | null;
  userAgent?: string | null;
  requestBody?: string | null;
  responseBody?: string | null;
  errorMessage?: string | null;
}
interface Paged {
  items: Log[];
  totalCount: number;
  page: number;
  pageSize: number;
}

/** Nhật ký API: phân trang máy chủ; nội dung đã được máy chủ che bí mật. Không có nút xoá nhật ký ở bản này. */
export default function LogsPage() {
  const { can } = useSession();
  const [search, setSearch] = useState("");
  const ds = useDebounced(search.trim());
  const [method, setMethod] = useState("");
  const [onlyErrors, setOnlyErrors] = useState(false);
  const [page, setPage] = usePageFor(`${ds}|${method}|${onlyErrors}`);
  const [open, setOpen] = useState<string | null>(null);
  const q = useQuery({
    queryKey: ["admin-logs", ds, method, onlyErrors, page],
    queryFn: ({ signal }) => bff<Paged>("/admin/logs", { query: { search: ds, method, onlyErrors: onlyErrors || undefined, page, pageSize: 30 }, signal }),
    enabled: can("QUAN_TRI.NHAT_KY"),
    placeholderData: (p) => p,
  });
  const detail = useQuery({ queryKey: ["admin-log", open], queryFn: ({ signal }) => bff<Log>(`/admin/logs/${open}`, { signal }), enabled: !!open });
  if (!can("QUAN_TRI.NHAT_KY")) return <ErrorState error={new BffError(403, "FORBIDDEN", "Cần quyền Nhật ký hệ thống")} />;
  return (
    <>
      <PageHeader title="Nhật ký API" />
      <div className="mb-4 flex flex-wrap gap-2">
        <Input className="max-w-xs" placeholder="Đường dẫn, người dùng, IP, lỗi…" value={search} onChange={(e) => setSearch(e.target.value)} aria-label="Tìm nhật ký" />
        <Select className="w-auto" value={method} onChange={(e) => setMethod(e.target.value)} aria-label="Phương thức">
          <option value="">Mọi phương thức</option>
          {["GET", "POST", "PUT", "PATCH", "DELETE"].map((m) => (
            <option key={m}>{m}</option>
          ))}
        </Select>
        <label className="flex items-center gap-2 text-sm">
          <input type="checkbox" checked={onlyErrors} onChange={(e) => setOnlyErrors(e.target.checked)} /> Chỉ lỗi
        </label>
      </div>
      <Card className="p-0 sm:p-0">
        {q.isPending ? (
          <div className="p-4">
            <LoadingBlock rows={8} />
          </div>
        ) : q.isError ? (
          <div className="p-4">
            <ErrorState error={q.error} onRetry={() => q.refetch()} />
          </div>
        ) : q.data.items.length === 0 ? (
          <div className="p-4">
            <EmptyState title="Không có nhật ký" />
          </div>
        ) : (
          <>
            <ul className="divide-y divide-[var(--border)] text-sm">
              {q.data.items.map((l) => (
                <li key={l.id}>
                  <button className="flex w-full flex-wrap items-center gap-2 px-4 py-2 text-left hover:bg-black/[0.02] dark:hover:bg-white/[0.03]" onClick={() => setOpen(l.id)}>
                    <Badge tone={l.statusCode >= 500 ? "red" : l.statusCode >= 400 ? "amber" : "green"}>{l.statusCode}</Badge>
                    <span className="font-mono text-xs">{l.method}</span>
                    <span className="min-w-0 flex-1 truncate font-mono text-xs">{l.path}</span>
                    <span className="text-xs text-muted">
                      {l.username ?? "—"} · {l.durationMs} ms · {formatDateTime(l.createdAt)}
                    </span>
                  </button>
                </li>
              ))}
            </ul>
            <div className="px-4 pb-3">
              <Pagination page={q.data.page} pageSize={q.data.pageSize} total={q.data.totalCount} onPage={setPage} />
            </div>
          </>
        )}
      </Card>
      <Drawer open={!!open} onClose={() => setOpen(null)} title="Chi tiết nhật ký" wide>
        {detail.isPending ? (
          <LoadingBlock />
        ) : detail.isError ? (
          <ErrorState error={detail.error} />
        ) : (
          <dl className="grid grid-cols-[120px_1fr] gap-2 text-sm">
            {(
              [
                ["Thời điểm", formatDateTime(detail.data.createdAt)],
                ["Người dùng", detail.data.username ?? "—"],
                ["Yêu cầu", `${detail.data.method} ${detail.data.path}${detail.data.queryString ?? ""}`],
                ["Trạng thái", `${detail.data.statusCode} · ${detail.data.durationMs} ms`],
                ["IP", detail.data.ipAddress ?? "—"],
                ["Trình duyệt", detail.data.userAgent ?? "—"],
                ["Lỗi", detail.data.errorMessage ?? "—"],
              ] as [string, string][]
            ).map(([k, v]) => (
              <div key={k} className="contents">
                <dt className="text-muted">{k}</dt>
                <dd className="break-all">{v}</dd>
              </div>
            ))}
            <dt className="text-muted">Nội dung gửi</dt>
            <dd>
              <pre className="max-h-60 overflow-auto rounded-lg surface-2 p-2 text-xs">{detail.data.requestBody ?? "(không lưu)"}</pre>
            </dd>
            <dt className="text-muted">Phản hồi</dt>
            <dd>
              <pre className="max-h-60 overflow-auto rounded-lg surface-2 p-2 text-xs">{detail.data.responseBody ?? "(không lưu)"}</pre>
            </dd>
          </dl>
        )}
      </Drawer>
    </>
  );
}
