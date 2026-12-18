"use client";

import { PageHeader } from "@/components/shell/shell";
import { useSession } from "@/components/providers";
import { ErrorState } from "@/components/ui/states";
import { BffError } from "@/lib/bff";
import { UsersManager, OwnersSearch } from "@/features/admin/users";

export default function UsersPage() {
  const { can } = useSession();
  return (
    <>
      <PageHeader title="Người dùng" subtitle="Tìm tài khoản, quản lý trạng thái, vai trò và dữ liệu" />
      {can("QUAN_TRI.NGUOI_DUNG") ? (
        <UsersManager />
      ) : can("QUAN_TRI.DU_LIEU_GIAO_DICH_XEM") ? (
        <OwnersSearch />
      ) : (
        <ErrorState error={new BffError(403, "FORBIDDEN", "Cần quyền Người dùng hoặc quyền xem dữ liệu người dùng")} />
      )}
    </>
  );
}
