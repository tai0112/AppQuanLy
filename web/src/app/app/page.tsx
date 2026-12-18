"use client";

import { PageHeader } from "@/components/shell/shell";
import { useSession } from "@/components/providers";
import { PersonalOverview } from "@/features/finance/personal-pages";

export default function OverviewPage() {
  const { session } = useSession();
  return (
    <>
      <PageHeader title={`Xin chào, ${session.displayName}`} subtitle="Tổng quan tài chính của bạn theo kỳ" />
      <PersonalOverview />
    </>
  );
}
