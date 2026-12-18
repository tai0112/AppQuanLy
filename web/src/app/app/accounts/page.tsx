"use client";

import { PageHeader } from "@/components/shell/shell";
import { useSession } from "@/components/providers";
import { ErrorState } from "@/components/ui/states";
import { BffError } from "@/lib/bff";
import { AccountsView } from "@/features/finance/accounts-view";

export default function AccountsPage() {
  const { session, can } = useSession();
  return (
    <>
      <PageHeader title="Nguồn tiền" subtitle="Số dư = số dư đầu + biến động (giao dịch, chuyển khoản, hũ, công nợ)" />
      {can("TAI_CHINH.TAI_KHOAN") ? <AccountsView scope={{ kind: "me", userId: session.userId }} /> : <ErrorState error={new BffError(403, "FORBIDDEN", "Chức năng Tài khoản chưa được cấp")} />}
    </>
  );
}
