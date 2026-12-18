"use client";

import { PageHeader } from "@/components/shell/shell";
import { PersonalTransactions } from "@/features/finance/personal-pages";

export default function TransactionsPage() {
  return (
    <>
      <PageHeader title="Lịch sử thu chi" subtitle="Thu, chi, chuyển khoản đã đồng bộ lên máy chủ" />
      <PersonalTransactions />
    </>
  );
}
