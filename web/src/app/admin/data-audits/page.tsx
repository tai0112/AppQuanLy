"use client";

import { PageHeader } from "@/components/shell/shell";
import { useSession } from "@/components/providers";
import { Card, ErrorState } from "@/components/ui/states";
import { BffError } from "@/lib/bff";
import { AuditsList } from "@/features/admin/audits-list";

export default function DataAuditsPage() {
  const { can } = useSession();
  return (
    <>
      <PageHeader title="Nhật ký truy cập dữ liệu" subtitle="Ai đã xem / sửa dữ liệu người dùng nào, khi nào, vì sao (gồm cả lượt bị từ chối)" />
      {can("QUAN_TRI.DU_LIEU_NHAT_KY") ? (
        <Card>
          <AuditsList />
        </Card>
      ) : (
        <ErrorState error={new BffError(403, "FORBIDDEN", "Cần quyền QUAN_TRI.DU_LIEU_NHAT_KY")} />
      )}
    </>
  );
}
