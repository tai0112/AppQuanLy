"use client";

import { PageHeader } from "@/components/shell/shell";
import { useSession } from "@/components/providers";
import { CategoriesView } from "@/features/finance/categories-view";

export default function CategoriesPage() {
  const { session } = useSession();
  return (
    <>
      <PageHeader title="Danh mục" subtitle="Danh mục thu / chi (thêm, sửa trên ứng dụng)" />
      <CategoriesView scope={{ kind: "me", userId: session.userId }} />
    </>
  );
}
