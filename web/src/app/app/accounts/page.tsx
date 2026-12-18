"use client";

import { PageHeader } from "@/components/shell/shell";
import { useSession } from "@/components/providers";
import { ErrorState } from "@/components/ui/states";
import { BffError } from "@/lib/bff";
import { PersonalAccounts } from "@/features/finance/personal-pages";

export default function AccountsPage() {
  const { can } = useSession();
  return (
    <>
      <PageHeader title="Nguồn tiền" subtitle="Số dư ban đầu và hiện tại của từng ví, tiền mặt, tài khoản ngân hàng" />
      {can("TAI_CHINH.TAI_KHOAN") ? <PersonalAccounts /> : <ErrorState error={new BffError(403, "FORBIDDEN", "Chức năng Tài khoản chưa được cấp")} />}
    </>
  );
}
