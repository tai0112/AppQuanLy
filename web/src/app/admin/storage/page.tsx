"use client";

import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { PageHeader } from "@/components/shell/shell";
import { useSession } from "@/components/providers";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/field";
import { Badge, Card, EmptyState, ErrorState, LoadingBlock } from "@/components/ui/states";
import { bff, BffError } from "@/lib/bff";
import { formatDateTime } from "@/lib/format";

interface Disk {
  measurable: boolean;
  totalBytes?: number | null;
  freeBytes?: number | null;
  usedPercent?: number | null;
  alertLevel: number;
}
interface Stats {
  fileCount: number;
  fileBytes: number;
  quotaStoredBytes: number;
  reservedBytes: number;
  activeReservations: number;
  tempBytes: number;
  tempFiles: number;
  disk: Disk;
  uploadsPausedUntil?: string | null;
  realDeleteEnabled: boolean;
  topUsers: { userId: string; username?: string | null; storedBytes: number; files: number }[];
}
interface Limit {
  key: string;
  group: string;
  label: string;
  unit: string;
  min: number;
  max: number;
  value?: number | null;
  overridden: boolean;
}
interface Rejection {
  dayKey: number;
  statusCode: number;
  code: string;
  area: string;
  count: number;
}
interface Audit {
  id: string;
  key: string;
  oldValue?: string | null;
  newValue?: string | null;
  actorName?: string | null;
  reason?: string | null;
  at: string;
}

function formatBytes(n?: number | null): string {
  if (n === undefined || n === null) return "—";
  if (n >= 1024 ** 3) return `${(n / 1024 ** 3).toFixed(1)} GB`;
  if (n >= 1024 ** 2) return `${(n / 1024 ** 2).toFixed(1)} MB`;
  if (n >= 1024) return `${(n / 1024).toFixed(1)} KB`;
  return `${n} B`;
}

function DiskBadge({ d }: { d: Disk }) {
  if (!d.measurable) return <Badge tone="amber">Không đo được</Badge>;
  const tone = d.alertLevel >= 90 ? "red" : d.alertLevel >= 80 ? "amber" : "green";
  return <Badge tone={tone}>{d.alertLevel > 0 ? `Cảnh báo ≥ ${d.alertLevel}%` : "Bình thường"}</Badge>;
}

/** Giới hạn & lưu trữ (P1): xem = Nhật ký hệ thống; sửa ngưỡng / tạm dừng upload cần thêm quyền QUAN_TRI.GIOI_HAN (máy chủ kiểm tra lại). */
export default function StoragePage() {
  const { can } = useSession();
  const canView = can("QUAN_TRI.NHAT_KY");
  const canEdit = can("QUAN_TRI.GIOI_HAN");
  const qc = useQueryClient();
  const stats = useQuery({ queryKey: ["ops-storage"], queryFn: ({ signal }) => bff<Stats>("/admin/ops/storage", { signal }), enabled: canView });
  const limits = useQuery({ queryKey: ["ops-limits"], queryFn: ({ signal }) => bff<Limit[]>("/admin/ops/limits", { signal }), enabled: canView });
  const rejections = useQuery({ queryKey: ["ops-rejections"], queryFn: ({ signal }) => bff<Rejection[]>("/admin/ops/rejections", { query: { days: 7 }, signal }), enabled: canView });
  const audits = useQuery({ queryKey: ["ops-audits"], queryFn: ({ signal }) => bff<Audit[]>("/admin/ops/audits", { query: { limit: 50 }, signal }), enabled: canView });
  const [reason, setReason] = useState("");
  const [minutes, setMinutes] = useState("60");
  const [edits, setEdits] = useState<Record<string, string>>({});
  const refresh = () => qc.invalidateQueries({ queryKey: ["ops-storage"] }).then(() => Promise.all([limits.refetch(), audits.refetch()]));
  const save = useMutation({
    mutationFn: (v: { key: string; value?: number }) =>
      v.value === undefined
        ? bff("/admin/ops/limits/reset", { method: "POST", body: { key: v.key, reason } })
        : bff("/admin/ops/limits", { method: "PUT", body: { key: v.key, value: v.value, reason } }),
    onSuccess: refresh,
  });
  const pause = useMutation({
    mutationFn: (resume: boolean) =>
      resume ? bff("/admin/ops/uploads/resume", { method: "POST", body: { reason } }) : bff("/admin/ops/uploads/pause", { method: "POST", body: { minutes: Number(minutes), reason } }),
    onSuccess: refresh,
  });
  if (!canView) return <ErrorState error={new BffError(403, "FORBIDDEN", "Cần quyền Nhật ký hệ thống")} />;
  const err = save.error ?? pause.error;
  return (
    <>
      <PageHeader title="Giới hạn & lưu trữ" subtitle="Chỉ số liệu và ngưỡng, không hiển thị nội dung người dùng" />
      <Card className="mb-4">
        {stats.isPending ? (
          <LoadingBlock />
        ) : stats.isError ? (
          <ErrorState error={stats.error} onRetry={() => stats.refetch()} />
        ) : (
          <div className="flex flex-col gap-2 text-sm" data-testid="ops-storage">
            <p>
              Ổ đĩa: <DiskBadge d={stats.data.disk} /> {stats.data.disk.measurable && `${stats.data.disk.usedPercent}% đã dùng · còn ${formatBytes(stats.data.disk.freeBytes)} / ${formatBytes(stats.data.disk.totalBytes)}`}
            </p>
            <p>
              Ảnh: {stats.data.fileCount} tệp · {formatBytes(stats.data.fileBytes)} · đang tải {stats.data.activeReservations} ({formatBytes(stats.data.reservedBytes)}) · tạm{" "}
              {stats.data.tempFiles} tệp ({formatBytes(stats.data.tempBytes)})
            </p>
            <p>
              Upload: {stats.data.uploadsPausedUntil ? <Badge tone="red">Tạm dừng đến {formatDateTime(stats.data.uploadsPausedUntil)}</Badge> : <Badge tone="green">Đang nhận</Badge>} · Xoá
              thật tệp chưa dùng: {stats.data.realDeleteEnabled ? "BẬT" : "tắt"}
            </p>
            {stats.data.topUsers.length > 0 && (
              <p className="text-muted">Dùng nhiều nhất: {stats.data.topUsers.slice(0, 5).map((u) => `@${u.username ?? u.userId.slice(0, 8)} ${formatBytes(u.storedBytes)}`).join(" · ")}</p>
            )}
          </div>
        )}
      </Card>

      {canEdit && (
        <Card className="mb-4">
          <div className="flex flex-wrap items-center gap-2 text-sm">
            <Input className="max-w-sm" placeholder="Lý do thay đổi (bắt buộc)" value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} aria-label="Lý do" />
            <Input className="w-24" type="number" min={1} max={10080} value={minutes} onChange={(e) => setMinutes(e.target.value)} aria-label="Số phút tạm dừng" />
            <Button variant="danger" size="sm" busy={pause.isPending} onClick={() => pause.mutate(false)}>
              Tạm dừng upload
            </Button>
            <Button variant="secondary" size="sm" busy={pause.isPending} onClick={() => pause.mutate(true)}>
              Mở lại upload
            </Button>
          </div>
          {err ? <p className="mt-2 text-sm text-red-600">{err instanceof BffError ? err.message : "Không lưu được"}</p> : null}
        </Card>
      )}

      <Card className="mb-4 p-0 sm:p-0">
        {limits.isPending ? (
          <div className="p-4">
            <LoadingBlock />
          </div>
        ) : limits.isError ? (
          <div className="p-4">
            <ErrorState error={limits.error} onRetry={() => limits.refetch()} />
          </div>
        ) : (
          <table className="w-full text-sm">
            <thead className="surface-2 text-left">
              <tr>
                <th className="px-4 py-2 font-medium">Ngưỡng</th>
                <th className="px-4 py-2 text-right font-medium">Hiện tại</th>
                <th className="hidden px-4 py-2 font-medium sm:table-cell">Cho phép</th>
                {canEdit && <th className="px-4 py-2 font-medium">Sửa</th>}
              </tr>
            </thead>
            <tbody>
              {limits.data.map((l) => (
                <tr key={l.key} className="border-t border-soft">
                  <td className="px-4 py-2">
                    {l.label} {l.overridden && <Badge tone="blue">đã ghi đè</Badge>}
                  </td>
                  <td className="px-4 py-2 text-right tabular-nums">{l.unit === "bytes" ? formatBytes(l.value) : (l.value ?? "—")}</td>
                  <td className="hidden px-4 py-2 text-muted sm:table-cell">
                    {l.min}–{l.max} {l.unit}
                  </td>
                  {canEdit && (
                    <td className="px-4 py-2">
                      <div className="flex gap-1">
                        <Input
                          className="w-32"
                          type="number"
                          min={l.min}
                          max={l.max}
                          value={edits[l.key] ?? ""}
                          placeholder={String(l.value ?? "")}
                          onChange={(e) => setEdits({ ...edits, [l.key]: e.target.value })}
                          aria-label={`Giá trị mới ${l.label}`}
                        />
                        <Button size="sm" disabled={!edits[l.key]} busy={save.isPending} onClick={() => save.mutate({ key: l.key, value: Number(edits[l.key]) })}>
                          Lưu
                        </Button>
                        {l.overridden && (
                          <Button size="sm" variant="ghost" busy={save.isPending} onClick={() => save.mutate({ key: l.key })}>
                            Mặc định
                          </Button>
                        )}
                      </div>
                    </td>
                  )}
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </Card>

      <div className="grid gap-4 md:grid-cols-2">
        <Card>
          <h3 className="mb-2 font-semibold">Yêu cầu bị từ chối (7 ngày)</h3>
          {rejections.isPending ? (
            <LoadingBlock rows={2} />
          ) : rejections.isError ? (
            <ErrorState error={rejections.error} />
          ) : rejections.data.length === 0 ? (
            <EmptyState title="Chưa có" />
          ) : (
            <ul className="flex flex-col gap-1 text-sm">
              {rejections.data.slice(0, 50).map((r) => (
                <li key={`${r.dayKey}-${r.statusCode}-${r.code}-${r.area}`} className="tabular-nums">
                  {r.dayKey} · {r.statusCode} {r.code} · {r.area} · <b>{r.count}</b>
                </li>
              ))}
            </ul>
          )}
        </Card>
        <Card>
          <h3 className="mb-2 font-semibold">Lịch sử thay đổi</h3>
          {audits.isPending ? (
            <LoadingBlock rows={2} />
          ) : audits.isError ? (
            <ErrorState error={audits.error} />
          ) : audits.data.length === 0 ? (
            <EmptyState title="Chưa có" />
          ) : (
            <ul className="flex flex-col gap-1 text-sm">
              {audits.data.map((a) => (
                <li key={a.id}>
                  {formatDateTime(a.at)} · {a.actorName ?? "hệ thống"} · {a.key}: {a.oldValue ?? "mặc định"} → {a.newValue ?? "mặc định"} {a.reason && `· ${a.reason}`}
                </li>
              ))}
            </ul>
          )}
        </Card>
      </div>
    </>
  );
}
