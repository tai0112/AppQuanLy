"use client";

import Link from "next/link";
import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { PageHeader } from "@/components/shell/shell";
import { initials } from "@/components/shell/shell";
import { useSession } from "@/components/providers";
import { Input } from "@/components/ui/field";
import { Badge, ErrorState, LoadingBlock } from "@/components/ui/states";
import { Icon } from "@/components/shell/icons";
import { Panel } from "@/features/finance/visual";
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
          {/* V4 "Chọn người dùng": ô tìm + danh sách dòng (ảnh đại diện, tên, trạng thái, "Xem thu chi →"). Không tự chọn người đầu tiên. */}
          <Panel title="Chọn người dùng" sub="Mỗi lần mở dữ liệu của một người cần nhập mục đích và được ghi nhật ký; người dùng xem lại được ở “Lịch sử truy cập”.">
            <Input
              className="v4-select mt-[18px] w-full max-w-md"
              placeholder="Tìm theo tên đăng nhập, email, tên hiển thị hoặc ID…"
              value={q}
              onChange={(e) => setQ(e.target.value)}
              aria-label="Tìm người dùng"
              autoFocus
            />
            <div className="mt-2" data-testid="owner-list">
              {owners.isPending ? (
                <LoadingBlock rows={5} />
              ) : owners.isError ? (
                <ErrorState error={owners.error} onRetry={() => owners.refetch()} />
              ) : owners.data.length === 0 ? (
                <div className="v4-empty">Không tìm thấy người dùng</div>
              ) : (
                <ul>
                  {owners.data.map((o) => (
                    <li key={o.id}>
                      <Link href={`/admin/users/${o.id}/data`} className="v4-item">
                        <span className="v4-avatar" aria-hidden>
                          {initials(o.displayName)}
                        </span>
                        <span className="min-w-0 flex-1 [overflow-wrap:anywhere]">
                          <b>
                            {o.displayName} <span className="font-normal text-muted">@{o.username}</span>
                          </b>
                          <small>
                            {o.emailMasked} · {o.lastSeenAt ? `hoạt động ${formatDateTime(o.lastSeenAt)}` : "chưa hoạt động"}
                          </small>
                        </span>
                        {o.isLocked && <Badge tone="red">Đã khoá</Badge>}
                        <span className="v4-link hidden shrink-0 sm:inline-flex">
                          Xem thu chi <Icon name="right" size={16} />
                        </span>
                        <Icon name="right" size={16} className="shrink-0 text-muted sm:hidden" />
                      </Link>
                    </li>
                  ))}
                </ul>
              )}
            </div>
          </Panel>
          <p className="text-xs text-muted">Hiển thị tối đa 50 người khớp từ khoá. Mỗi lượt xem / ghi được ghi nhật ký kèm mục đích; người dùng xem lại được ở “Lịch sử truy cập”.</p>
        </div>
      )}
    </>
  );
}
