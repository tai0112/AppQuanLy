"use client";

import Link from "next/link";
import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { PageHeader } from "@/components/shell/shell";
import { initials } from "@/components/shell/shell";
import { useSession } from "@/components/providers";
import { Input } from "@/components/ui/field";
import { Badge, Card, EmptyState, ErrorState, LoadingBlock } from "@/components/ui/states";
import { bff } from "@/lib/bff";
import { formatDateTime } from "@/lib/format";
import { useDebounced } from "@/lib/hooks";
import { MissingViewPermission } from "@/features/admin/user-data";
import type { DataCapabilities, DataOwner } from "@/features/admin/types";

/**
 * Thu chi người dùng: tìm theo tài khoản rồi chọn người (không tự chọn người đầu tiên) → trang dữ liệu người dùng,
 * mở phiên có mục đích rồi vào thẳng "Lịch sử thu chi · Tất cả thời gian".
 */
export default function AdminFinancePage() {
  const { session, can } = useSession();
  const [q, setQ] = useState("");
  const dq = useDebounced(q.trim());
  const allowed = can("QUAN_TRI.DU_LIEU_GIAO_DICH_XEM");
  const owners = useQuery({
    queryKey: ["data-owners", dq],
    queryFn: ({ signal }) => bff<DataOwner[]>("/admin/data/owners", { query: { q: dq }, signal }),
    enabled: allowed,
    placeholderData: (p) => p,
  });
  const caps = useQuery({ queryKey: ["data-caps", session.userId], queryFn: ({ signal }) => bff<DataCapabilities>("/admin/data/capabilities", { signal }), enabled: allowed });
  const c = caps.data;
  return (
    <>
      <PageHeader title="Thu chi người dùng" subtitle="Chọn một người để xem toàn bộ lịch sử thu chi, tổng quan, nguồn tiền và danh mục của họ" />
      {!allowed ? (
        <MissingViewPermission />
      ) : (
        <div className="flex flex-col gap-4">
          {c && (
            <p className="flex flex-wrap gap-1.5 text-sm" aria-label="Quyền của bạn">
              <span className="text-muted">Quyền của bạn:</span>
              <Badge tone="blue">Xem</Badge>
              {c.canViewImages && <Badge tone="blue">Xem ảnh</Badge>}
              {c.canCreate && <Badge tone="amber">Thêm</Badge>}
              {c.canEdit && <Badge tone="amber">Sửa</Badge>}
              {c.canDelete && <Badge tone="amber">Xoá</Badge>}
              {!c.writeFeatureEnabled && c.hasWritePermission && <Badge>Ghi đang tắt trên máy chủ (WebData:AdminWriteEnabled)</Badge>}
            </p>
          )}
          <Input className="max-w-md" placeholder="Tìm theo tên đăng nhập, email, tên hiển thị hoặc ID…" value={q} onChange={(e) => setQ(e.target.value)} aria-label="Tìm người dùng" autoFocus />
          <Card className="p-0 sm:p-0">
            {owners.isPending ? (
              <div className="p-4">
                <LoadingBlock rows={5} />
              </div>
            ) : owners.isError ? (
              <div className="p-4">
                <ErrorState error={owners.error} onRetry={() => owners.refetch()} />
              </div>
            ) : owners.data.length === 0 ? (
              <div className="p-4">
                <EmptyState title="Không tìm thấy người dùng" />
              </div>
            ) : (
              <ul className="divide-y divide-[var(--border)]">
                {owners.data.map((o) => (
                  <li key={o.id}>
                    <Link href={`/admin/users/${o.id}/data`} className="flex min-h-14 items-center gap-3 px-4 py-3 hover:bg-black/[0.02] dark:hover:bg-white/[0.03]">
                      <span className="grid size-10 shrink-0 place-items-center rounded-full bg-brand-500/15 text-sm font-semibold text-brand-600 dark:text-brand-100" aria-hidden>
                        {initials(o.displayName)}
                      </span>
                      <span className="min-w-0 flex-1">
                        <span className="block truncate font-medium">
                          {o.displayName} <span className="font-normal text-muted">@{o.username}</span>
                        </span>
                        <span className="block truncate text-xs text-muted">
                          {o.emailMasked} · {o.lastSeenAt ? `hoạt động ${formatDateTime(o.lastSeenAt)}` : "chưa hoạt động"}
                        </span>
                      </span>
                      {o.isLocked && <Badge tone="red">Đã khoá</Badge>}
                      <span className="hidden text-sm font-medium text-brand-600 sm:inline dark:text-brand-100">Xem thu chi →</span>
                    </Link>
                  </li>
                ))}
              </ul>
            )}
          </Card>
          <p className="text-xs text-muted">Hiển thị tối đa 50 người khớp từ khoá. Mỗi lượt xem / ghi được ghi nhật ký kèm mục đích; người dùng xem lại được ở “Lịch sử truy cập”.</p>
        </div>
      )}
    </>
  );
}
