"use client";

import { useRouter } from "next/navigation";
import { PageHeader } from "@/components/shell/shell";
import { useSession } from "@/components/providers";
import { OverviewView } from "@/features/finance/overview-view";

export default function OverviewPage() {
  const { session, can } = useSession();
  const router = useRouter();
  return (
    <>
      <PageHeader title={`Xin chào, ${session.displayName}`} subtitle="Tổng quan tài chính theo kỳ" />
      <OverviewView
        scope={{ kind: "me", userId: session.userId }}
        showBalances={can("TAI_CHINH.TAI_KHOAN")}
        onOpenList={(m, type) => router.push(`/app/transactions?m=${m}${type ? `&type=${type}` : ""}`)}
      />
    </>
  );
}
