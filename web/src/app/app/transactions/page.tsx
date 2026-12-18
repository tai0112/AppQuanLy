"use client";

import { Suspense } from "react";
import { PageHeader } from "@/components/shell/shell";
import { useSession } from "@/components/providers";
import { LoadingBlock } from "@/components/ui/states";
import { TransactionsView } from "@/features/finance/transactions-view";

export default function TransactionsPage() {
  const { session } = useSession();
  return (
    <>
      <PageHeader title="Giao dịch" subtitle="Thu, chi, chuyển khoản đã đồng bộ lên máy chủ" />
      <Suspense fallback={<LoadingBlock rows={6} />}>
        <TransactionsView scope={{ kind: "me", userId: session.userId }} urlSync />
      </Suspense>
    </>
  );
}
